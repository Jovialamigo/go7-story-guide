import SwiftUI
import AppKit
import UniformTypeIdentifiers

enum Model: String, CaseIterable, Identifiable {
    case terra, sol, luna, flash
    var id: String { rawValue }
    var name: String { rawValue.capitalized }
    var label: String {
        switch self {
        case .terra: return "GPT-6.1"
        case .sol: return "GPT-6.2"
        case .luna: return "GPT-6"
        case .flash: return "DeepSeek · API"
        }
    }
}
struct SectionInfo: Decodable, Identifiable {
    let number: Int, title: String, count: Int
    var id: Int { number }
}
struct Plan: Decodable {
    let filename: String
    let title: String, sha: String, episodes: Int, paragraphs: Int, start: Int, end: Int
    let sections: [SectionInfo]
}
struct Options: Equatable {
    var reference: URL?
    var compare = false, model: Model = .terra, models: Set<Model> = [.terra,.sol,.luna]
    var mode = 0, window = 48000, samples = 2
    var chosen: [Model] { compare ? Model.allCases.filter { models.contains($0) } : [model] }
    var flash: Bool { chosen.contains(.flash) }
    var provider: String { flash ? (chosen.count > 1 ? "Codex и DeepSeek Flash" : "DeepSeek Flash") : "Codex" }
    func base(_ plan: Plan) -> Int { (compare ? min(plan.episodes,samples) : plan.episodes) * chosen.count * 3 }
    func args(_ book: URL, plan: Bool = false) -> [String] {
        let common = [book.path, "--window",String(window)]
        if plan { return ["plan"] + common + ["--json"] }
        if compare {
            var a = ["compare"] + common + ["--samples",String(samples),"--models"] + chosen.map(\.rawValue)
            if let reference {a += ["--reference",reference.path]}
            return a
        }
        var a = ["build"] + common + ["--model",model.rawValue,"--effort",mode == 0 ? "low" : "high"]
        if mode == 0 { a.append("--local-picks") }
        if mode == 2 { a.append("--deep") }
        return a
    }
    func result(_ book: URL, _ plan: Plan) -> URL {
        book.deletingLastPathComponent().appendingPathComponent(compare ?
            "comparison/\(plan.sha)/comparison.md" : "output/koreader/storyguides/\(plan.filename)")
    }
}

final class Runner {
    static func process(_ args: [String], sha: String?) -> Process {
        let p = Process()
        let root = Bundle.main.resourceURL!
        p.executableURL = root.appendingPathComponent("go7")
        p.currentDirectoryURL = root
        p.arguments = args
        var env = ProcessInfo.processInfo.environment
        env["PATH"] = "/opt/homebrew/bin:/usr/local/bin:" + (env["PATH"] ?? "/usr/bin:/bin")
        env["PYTHONPATH"] = nil
        env["PYTHONUNBUFFERED"] = "1"
        env["GO7_GUI"] = "1"
        env["GO7_SHA"] = sha
        p.environment = env
        p.standardInput = FileHandle.nullDevice
        return p
    }
    static func run(_ p: Process, progress: @escaping (String)->Void,
                    done: @escaping (Bool,String)->Void) {
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = pipe
        do { try p.run() } catch { done(false,error.localizedDescription); return }
        DispatchQueue.global(qos:.userInitiated).async {
            var bytes = Data()
            while true {
                let more = pipe.fileHandleForReading.availableData
                if more.isEmpty { break }
                bytes.append(more)
                let line = String(decoding:more,as:UTF8.self).split(separator:"\n").last.map(String.init) ?? ""
                DispatchQueue.main.async { progress(line) }
            }
            p.waitUntilExit()
            let success = p.terminationStatus == 0
            let output = String(decoding:bytes,as:UTF8.self)
            DispatchQueue.main.async { done(success,output) }
        }
    }
}

@MainActor final class Session: ObservableObject {
    @Published var book: URL?
    @Published var plan: Plan?
    @Published var options = Options()
    @Published var loading = false
    @Published var showPlan = false
    @Published var busy = false
    @Published var stopping = false
    @Published var status = ""
    @Published var error = ""
    @Published var result: URL?
    private var current: Process?
    private var token = UUID()
    func choose() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [UTType(filenameExtension:"epub")!]
        panel.prompt = "Выбрать EPUB"
        if panel.runModal() == .OK, let url = panel.url { options.reference = nil; book = url.resolvingSymlinksInPath(); refresh() }
    }
    func chooseReference() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        panel.prompt = "Выбрать эталон"
        if panel.runModal() == .OK {options.reference = panel.url}
    }
    func refresh() {
        guard let book, !busy else {return}
        let key = UUID()
        token = key
        loading = true; plan = nil; error = ""; status = ""; result = nil
        let p = Runner.process(options.args(book,plan:true),sha:nil)
        Runner.run(p,progress:{_ in}) { ok, text in
            guard key == self.token else {return}
            self.loading = false
            if ok, let plan = try? JSONDecoder().decode(Plan.self,from:Data(text.utf8)) {
                self.plan = plan
            } else { self.error = String(text.suffix(300)) }
        }
    }
    func launch() {
        guard let book, let plan, !busy, !loading else {return}
        let path = options.result(book,plan)
        let alert = NSAlert()
        alert.messageText = options.compare ? "Начать сравнение?" : "Создать справочник?"
        var detail = "Текст выбранных эпизодов получит \(options.provider). Базовых запросов без кеша — \(options.base(plan))."
        if !options.compare && options.mode != 0 {detail += " Редактура или отбор фактов потребуют дополнительных обращений."}
        if options.flash {detail += "\n\nDeepSeek Flash спишет плату по тарифу API. Лимит в долларах не установлен."}
        if FileManager.default.fileExists(atPath:path.path) {detail += "\n\nПредыдущий результат в этой папке будет заменён."}
        alert.informativeText = detail
        alert.addButton(withTitle:options.flash ? "Запустить с оплатой" : "Запустить")
        let cancelButton = alert.addButton(withTitle:"Отмена")
        if options.flash {
            alert.buttons[0].keyEquivalent = ""
            cancelButton.keyEquivalent = "\r"
        }
        guard alert.runModal() == .alertFirstButtonReturn else {return}
        busy = true; stopping = false; error = ""; status = "Подготовка…"; result = nil
        let p = Runner.process(options.args(book),sha:plan.sha)
        current = p
        Runner.run(p,progress:{ line in
            if !self.stopping { self.status = line }
        }) { ok, text in
            self.busy = false; self.current = nil
            // A second edition can arrive while a long build is running.
            var resultURL = path
            if !self.options.compare, let last = text.split(separator:"\n").last {
                let actual = URL(fileURLWithPath:String(last))
                if actual.deletingLastPathComponent().path == path.deletingLastPathComponent().path,
                   actual.lastPathComponent.hasSuffix(".go7.json") {
                    resultURL = actual
                }
            }
            if self.stopping {self.status = "Остановлено. Завершённые ответы остались в кеше."}
            else if ok && FileManager.default.fileExists(atPath:resultURL.path) {
                self.result = resultURL
                self.status = self.options.compare ? "Сравнение готово" : "Справочник готов"
            } else {self.status = ""; self.error = String(text.suffix(360))}
            self.stopping = false
        }
    }
    func cancel() {
        guard let current, current.isRunning else {return}
        status = "Останавливаю…"; stopping = true; current.terminate()
    }
}

struct MainView: View {
    @ObservedObject var s: Session
    private let accent = Color(red:0.03,green:0.47,blue:0.42)
    private var selection: some View {
        HStack(spacing:10) {
            ForEach(Model.allCases) { m in
                let selected = s.options.chosen.contains(m)
                Button {
                    if s.options.compare {
                        if selected { s.options.models.remove(m) } else { s.options.models.insert(m) }
                    } else {s.options.model = m}
                } label: {
                    VStack(alignment:.leading,spacing:5) {
                        HStack {
                            Text(m.name).font(.system(size:16,weight:.semibold))
                            Spacer()
                            Image(systemName:selected ? "checkmark.circle.fill" : (s.options.compare ? "square" : "circle"))
                                .foregroundStyle(selected ? accent : Color.secondary.opacity(0.55))
                        }
                        Text(m.label).font(.caption).foregroundStyle(.secondary)
                    }.padding(12).frame(maxWidth:.infinity,alignment:.leading)
                        .background(selected ? accent.opacity(0.10) : Color(nsColor:.controlBackgroundColor),in:RoundedRectangle(cornerRadius:11))
                        .overlay(RoundedRectangle(cornerRadius:11).stroke(selected ? accent : Color.secondary.opacity(0.23),lineWidth:selected ? 1.6 : 1))
                        .contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityValue(selected ? "Выбрано" : "")
            }
        }
    }
    var body: some View {
        VStack(alignment:.leading,spacing:18) {
            VStack(alignment:.leading,spacing:18) {
                HStack(spacing:14) {
                    Image(systemName:"book.pages.fill").font(.system(size:30)).foregroundStyle(accent)
                    VStack(alignment:.leading,spacing:4) {
                        Text(s.plan?.title ?? s.book?.lastPathComponent ?? "Выберите книгу").font(.title2.bold()).lineLimit(1)
                        Text(s.book?.lastPathComponent ?? "EPUB для KOReader на BOOX").foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                    }
                    Spacer()
                    Button(s.book == nil ? "Выбрать EPUB…" : "Сменить книгу…") {s.choose()}
                }
                Picker("Задача",selection:$s.options.compare) {
                    Text("Вся книга").tag(false)
                    Text("Сравнить модели").tag(true)
                }.labelsHidden().pickerStyle(.segmented).controlSize(.large)
                VStack(alignment:.leading,spacing:9) {
                    Text(s.options.compare ? "Выберите минимум две модели" : "Модель").font(.headline)
                    selection
                }
                if s.options.compare {
                    HStack {
                        Button(s.options.reference == nil ? "Добавить эталон…" : "Сменить эталон…") {s.chooseReference()}
                            .disabled(s.plan == nil)
                        if let ref = s.options.reference {
                            Text(ref.lastPathComponent).lineLimit(1).truncationMode(.middle).foregroundStyle(.secondary)
                            Button {s.options.reference=nil} label:{ Image(systemName:"xmark.circle") }.buttonStyle(.plain)
                        } else {Text("Готовый .go7.json для оценки имён").foregroundStyle(.secondary)}
                        Spacer()
                    }
                    HStack {
                        Text("Эпизоды с начала")
                        Spacer()
                        Stepper("\(s.options.samples)",value:$s.options.samples,in:1...20)
                        Text("Быстрый режим").foregroundStyle(.secondary)
                    }
                } else {
                    VStack(alignment:.leading,spacing:6) {
                        Picker("Проверка",selection:$s.options.mode) {
                            Text("Быстрая").tag(0)
                            Text("Стандартная").tag(1)
                            Text("Расширенная").tag(2)
                        }.pickerStyle(.segmented)
                        Text(["Ключевые факты выбираются на Mac.","Модель дополнительно выбирает ключевые факты.","Модель перепроверяет роли, связи и смысл пересказов."][s.options.mode])
                            .font(.callout).foregroundStyle(.secondary)
                    }
                }
                HStack {
                    Picker("Размер эпизода",selection:$s.options.window) {
                        Text("9 500 символов").tag(9500)
                        Text("24 000 символов").tag(24000)
                        Text("48 000 символов").tag(48000)
                    }.frame(width:258)
                    Spacer()
                    Text("Меньше эпизод — чаще обновления").foregroundStyle(.secondary).font(.callout)
                }
                HStack {
                    if let p = s.plan {
                        VStack(alignment:.leading,spacing:5) {
                            Text("Эпизодов \(s.options.compare ? min(s.options.samples,p.episodes) : p.episodes) из \(p.episodes)  ·  Базовых запросов \(s.options.base(p))").fontWeight(.semibold)
                            Text("Разделы EPUB \(p.start)–\(p.end)  ·  Без учёта кеша и дополнительных проверок").font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button("Разделы…") { s.showPlan = true }
                    } else if s.loading {
                        ProgressView().controlSize(.small); Text("Читаю структуру EPUB…")
                    } else { Text("Выберите EPUB, чтобы рассчитать объём работы.").foregroundStyle(.secondary) }
                }.frame(maxWidth:.infinity,minHeight:38,alignment:.leading).padding(13)
                    .background(Color.secondary.opacity(0.075),in:RoundedRectangle(cornerRadius:10))
            }.disabled(s.busy)
            if !s.error.isEmpty { Text(s.error).foregroundStyle(.red).textSelection(.enabled).lineLimit(5) }
            if !s.status.isEmpty {
                HStack {
                    if s.busy {ProgressView().controlSize(.small)}
                    Text(s.status).lineLimit(2).truncationMode(.middle).textSelection(.enabled)
                    Spacer()
                    if let url=s.result { Button("Показать в Finder") {NSWorkspace.shared.activateFileViewerSelecting([url])} }
                }
            }
            Divider()
            HStack(spacing:10) {
                Image(systemName:s.options.flash ? "creditcard" : "lock.shield").foregroundStyle(s.options.flash ? Color.orange : accent)
                Text(s.options.flash ? "Запросы Flash оплачиваются отдельно.\nПеред отправкой потребуется подтверждение." : "Используется ваш аккаунт Codex.\nТекст отправится только после подтверждения.")
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
                Spacer()
                if s.busy {
                    Button("Остановить") { s.cancel() }.disabled(s.stopping)
                } else {
                    Button(s.options.compare ? "Сравнить" : "Создать справочник") {s.launch()}
                        .buttonStyle(.borderedProminent).controlSize(.large)
                        .disabled(s.plan == nil || s.loading || (s.options.compare && s.options.models.count < 2))
                }
            }
        }.padding(24).frame(width:640).fixedSize(horizontal:false,vertical:true).tint(accent)
        .onChange(of:s.options.window) { _,_ in s.refresh() }
        .onChange(of:s.options) { _,_ in s.result=nil; s.status=""; if s.plan != nil {s.error=""} }
        .sheet(isPresented:$s.showPlan) {
            VStack(alignment:.leading) {
                Text("Разделы EPUB").font(.title2.bold())
                Text("Отмечены разделы полной сборки. Изменить границы можно через --start и --end в Терминале.").foregroundStyle(.secondary)
                if let p=s.plan {
                    List(p.sections) { row in
                        HStack {
                            Image(systemName:(p.start...p.end).contains(row.number) ? "checkmark.circle.fill" : "minus.circle").foregroundStyle(accent)
                            Text("\(row.number)").monospacedDigit()
                            Text(row.title.isEmpty ? "Без названия" : row.title)
                            Spacer()
                            Text("\(row.count) абз.").foregroundStyle(.secondary)
                        }
                    }
                }
                HStack {Spacer(); Button("Закрыть") {s.showPlan=false}.keyboardShortcut(.defaultAction)}
            }.padding(20).frame(width:500,height:420)
        }
    }
}

@MainActor final class AppDelegate: NSObject, NSApplicationDelegate {
    let session = Session()
    func applicationShouldTerminateAfterLastWindowClosed(_ sender:NSApplication) -> Bool {true}
    func applicationWillTerminate(_ notification:Notification) {session.cancel()}
}
@main struct StoryGuide: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var delegate
    var body: some Scene {
        Window("GO7 Story Guide",id:"main") {
            MainView(s:delegate.session)
        }.windowResizability(.contentSize)
    }
}
