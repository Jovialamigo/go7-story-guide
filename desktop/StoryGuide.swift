import SwiftUI
import AppKit
import UniformTypeIdentifiers

// Follow the Mac interface language. The guide language is independent.
private let russianUI = Locale.preferredLanguages.first?.lowercased().hasPrefix("ru") == true
private func localized(_ ru: String, _ en: String) -> String { russianUI ? ru : en }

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
struct RangeOptions: Equatable {
    var start: Int?, end: Int?
    var scenes = "auto", roles = false
    var edits: URL?
}
struct Options: Equatable {
    var language = russianUI ? "ru" : "en"
    var range = RangeOptions()
    var reference: URL?
    var compare = false, model: Model = .terra, models: Set<Model> = [.terra,.sol,.luna]
    var world = false
    var mode = 0, window = 48000, samples = 2
    var chosen: [Model] { compare ? Model.allCases.filter { models.contains($0) } : [model] }
    var flash: Bool { chosen.contains(.flash) }
    var provider: String { flash ? (chosen.count > 1 ? localized("Codex и DeepSeek Flash", "Codex and DeepSeek Flash") : "DeepSeek Flash") : "Codex" }
    func base(_ plan: Plan) -> Int { (compare ? min(plan.episodes,samples) : plan.episodes) * chosen.count * (world && !compare ? 4 : 3) }
    func args(_ book: URL, plan: Bool = false) -> [String] {
        var common = [book.path, "--language",language, "--window",String(window)]
        if let file = range.edits { common += ["--edits",file.path] }
        else {
            if let n = range.start { common += ["--start",String(n)] }
            if let n = range.end { common += ["--end",String(n)] }
            if range.roles { common.append("--roles") }
            if range.scenes != "auto" { common += ["--scenes",range.scenes] }
        }
        if plan { return ["plan"] + common + ["--json"] }
        if compare {
            var a = ["compare"] + common + ["--samples",String(samples),"--models"] + chosen.map(\.rawValue)
            if let reference {a += ["--reference",reference.path]}
            return a
        }
        var a = ["build"] + common + ["--model",model.rawValue,"--effort",mode == 0 ? "low" : "high"]
        if mode == 0 { a.append("--local-picks") }
        if mode == 2 { a.append("--deep") }
        if world { a.append("--world") }
        return a
    }
    func result(_ book: URL, _ plan: Plan) -> URL {
        let suffix = language == "en" ? "-en" : ""
        return book.deletingLastPathComponent().appendingPathComponent(compare ?
            "comparison\(suffix)/\(plan.sha)/comparison.md" : "output\(suffix)/koreader/storyguides/\(plan.filename)")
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
        env["GO7_UI_LANGUAGE"] = russianUI ? "ru" : "en"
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
    @Published var draft = RangeOptions()
    @Published var showPlan = false
    @Published var busy = false
    @Published var stopping = false
    @Published var status = ""
    @Published var error = ""
    @Published var result: URL?
    private var current: Process?
    private var token = UUID()
    private var planData: Data?
    func savePlan() {
        guard let planData, let book, plan != nil else { return }
        let panel=NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.nameFieldStringValue = book.deletingPathExtension().lastPathComponent + ".edits.json"
        panel.message = localized("Сохранить текущие границы и правки для повторной сборки этого EPUB. Выберите новое имя.", "Save the selected range and edits to reuse with this EPUB. Choose a new filename.")
        guard panel.runModal() == .OK, let url=panel.url else { return }
        do {
            try planData.write(to:url,options:.withoutOverwriting)
        } catch { self.error=localized("План не сохранён. Выберите новое имя или другую папку.", "Plan not saved. Choose a different name or folder.") }
    }
    func choose() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [UTType(filenameExtension:"epub")!]
        panel.prompt = localized("Выбрать EPUB", "Choose EPUB")
        if panel.runModal() == .OK, let url = panel.url { options.reference = nil; options.range = RangeOptions(); book = url.resolvingSymlinksInPath(); refresh() }
    }
    func chooseReference() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        panel.prompt = localized("Выбрать эталон", "Choose reference")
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
                let decoded = try? JSONSerialization.jsonObject(with:Data(text.utf8)) as? [String:Any]
                self.planData = decoded?["profile"].flatMap { try? JSONSerialization.data(withJSONObject:$0,options:[.prettyPrinted,.sortedKeys]) }
            } else { self.error = String(text.suffix(300)) }
        }
    }
    func launch() {
        guard let book, let plan, !busy, !loading else {return}
        let path = options.result(book,plan)
        let alert = NSAlert()
        alert.messageText = options.compare ? localized("Начать сравнение?", "Start comparison?") : localized("Создать справочник?", "Create guide?")
        var detail = localized("Текст выбранных эпизодов получит \(options.provider). Базовых запросов без кеша — \(options.base(plan)).", "The selected text will go to \(options.provider). Estimated base requests without caching — \(options.base(plan)).")
        if !options.compare && options.mode != 0 {detail += localized(" Редактура или отбор фактов потребуют дополнительных обращений.", " Editing or fact selection will require additional requests.")}
        if options.world && !options.compare { detail += localized(" Включена разметка мира книги.", " World and storyline connections enabled.") }
        if options.flash {detail += localized("\n\nDeepSeek Flash спишет плату по тарифу API. Лимит в долларах не установлен.", "\n\nDeepSeek Flash charges API fees. There is no spending cap.")}
        if options.compare && FileManager.default.fileExists(atPath:path.path) {detail += localized("\n\nПредыдущий отчёт будет заменён.", "\n\nThis will replace the previous report.")}
        else if FileManager.default.fileExists(atPath:path.path) {detail += localized("\n\nПредыдущий справочник будет сохранён в .backups. Сменить границы поверх готового файла нельзя.", "\n\nThe previous guide will be backed up in .backups. Use a separate output folder if the range changes.")}
        alert.informativeText = detail
        alert.addButton(withTitle:options.flash ? localized("Запустить с оплатой", "Start paid requests") : localized("Запустить", "Start"))
        let cancelButton = alert.addButton(withTitle:localized("Отмена", "Cancel"))
        if options.flash {
            alert.buttons[0].keyEquivalent = ""
            cancelButton.keyEquivalent = "\r"
        }
        guard alert.runModal() == .alertFirstButtonReturn else {return}
        run(options.args(book),path,plan)
    }
    func exportReviewed(index: Bool = false) {
        guard let book, let plan, !busy, !loading, !options.compare else { return }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        panel.message = index ? localized("Выберите готовый .go7.json для этого EPUB. Индекс строится на Mac без ИИ.", "Select the .go7.json for this EPUB. The index is built locally without AI.") : localized("Выберите рабочий guide.json для этой книги. Экспорт пройдёт без запросов к модели. Границы берутся из разметки.", "Select the working guide.json for this book. Export reuses its boundaries and runs without AI.")
        panel.prompt = index ? localized("Добавить индекс", "Add index") : localized("Экспортировать", "Export")
        guard panel.runModal() == .OK, let url = panel.url else { return }
        var args = [index ? "index" : "export",book.path,"--guide",url.path,"--language",options.language]
        if !index, let file = options.range.edits { args += ["--edits",file.path] }
        run(args,options.result(book,plan),plan)
    }
    private func run(_ args: [String], _ path: URL, _ plan: Plan) {
        busy = true; stopping = false; error = ""; status = localized("Подготовка…", "Preparing…"); result = nil
        let p = Runner.process(args,sha:plan.sha)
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
            if self.stopping {self.status = localized("Остановлено. Завершённые ответы остались в кеше.", "Stopped. Completed responses are cached.")}
            else if ok && FileManager.default.fileExists(atPath:resultURL.path) {
                self.result = resultURL
                self.status = self.options.compare ? localized("Сравнение готово", "Comparison ready") : localized("Справочник готов", "Guide ready")
            } else {self.status = ""; self.error = String(text.suffix(360))}
            self.stopping = false
        }
    }
    func cancel() {
        guard let current, current.isRunning else {return}
        status = localized("Останавливаю…", "Stopping…"); stopping = true; current.terminate()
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
                }.buttonStyle(.plain).accessibilityValue(selected ? localized("Выбрано", "Selected") : "")
            }
        }
    }
    var body: some View {
        VStack(alignment:.leading,spacing:18) {
            VStack(alignment:.leading,spacing:18) {
                HStack(spacing:14) {
                    Image(nsImage: NSApplication.shared.applicationIconImage)
                        .resizable().scaledToFit().frame(width:52,height:52).accessibilityHidden(true)
                    VStack(alignment:.leading,spacing:4) {
                        Text(s.plan?.title ?? s.book?.lastPathComponent ?? localized("Выберите книгу", "Choose a book")).font(.title2.bold()).lineLimit(1)
                        Text(s.book?.lastPathComponent ?? localized("EPUB для KOReader", "EPUB for KOReader")).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                    }
                    Spacer()
                    Button(s.book == nil ? localized("Выбрать EPUB…", "Choose EPUB…") : localized("Сменить книгу…", "Change book…")) {s.choose()}
                }
                HStack {
                    Picker(localized("Задача", "Task"),selection:$s.options.compare) {
                        Text(localized("Справочник", "Guide")).tag(false)
                        Text(localized("Сравнить модели", "Compare models")).tag(true)
                    }.labelsHidden().pickerStyle(.segmented).controlSize(.large)
                    Picker(localized("Язык справочника", "Guide language"), selection:$s.options.language) {
                        Text("English").tag("en")
                        Text("Русский").tag("ru")
                    }.fixedSize()
                }
                VStack(alignment:.leading,spacing:9) {
                    Text(s.options.compare ? localized("Выберите минимум две модели", "Select at least two models") : localized("Модель", "Model")).font(.headline)
                    selection
                }
                if s.options.compare {
                    HStack {
                        Button(s.options.reference == nil ? localized("Добавить эталон…", "Add reference…") : localized("Сменить эталон…", "Change reference…")) {s.chooseReference()}
                            .disabled(s.plan == nil)
                        if let ref = s.options.reference {
                            Text(ref.lastPathComponent).lineLimit(1).truncationMode(.middle).foregroundStyle(.secondary)
                            Button {s.options.reference=nil} label:{ Image(systemName:"xmark.circle") }.buttonStyle(.plain)
                        } else {Text(localized("Готовый .go7.json для оценки имён", "Use a .go7.json to check names")).foregroundStyle(.secondary)}
                        Spacer()
                    }
                    HStack {
                        Text(localized("Эпизоды с начала", "Episodes from the start"))
                        Spacer()
                        Stepper("\(s.options.samples)",value:$s.options.samples,in:1...20)
                        Text(localized("Быстрый режим", "Quick mode")).foregroundStyle(.secondary)
                    }
                } else {
                    VStack(alignment:.leading,spacing:6) {
                        Toggle(localized("Мир книги и связи сюжетных линий", "World and storyline connections"),isOn:$s.options.world)
                            .help(localized("Места, организации, предметы и понятия. Ещё один запрос на эпизод.", "Places, organizations, objects and concepts. One extra request per episode."))
                        Picker(localized("Проверка", "Review"),selection:$s.options.mode) {
                            Text(localized("Быстрая", "Quick")).tag(0)
                            Text(localized("Стандартная", "Standard")).tag(1)
                            Text(localized("Расширенная", "In-depth")).tag(2)
                        }.pickerStyle(.segmented)
                        Text([localized("Ключевые факты выбираются на Mac.", "Select key facts locally."),localized("Модель дополнительно выбирает ключевые факты.", "Ask the model to select key facts."),localized("Модель перепроверяет роли, связи и смысл пересказов.", "Double-check roles, relationships and recap accuracy.")][s.options.mode])
                            .font(.callout).foregroundStyle(.secondary)
                    }
                }
                HStack {
                    Picker(localized("Размер эпизода", "Episode size"),selection:$s.options.window) {
                        Text(localized("9 500 символов", "9,500 characters")).tag(9500)
                        Text(localized("24 000 символов", "24,000 characters")).tag(24000)
                        Text(localized("48 000 символов", "48,000 characters")).tag(48000)
                    }.frame(width:258)
                    Spacer()
                    Text(localized("Меньше эпизод — чаще обновления", "Shorter episodes update more often")).foregroundStyle(.secondary).font(.callout)
                }
                HStack {
                    if let p = s.plan {
                        VStack(alignment:.leading,spacing:5) {
                            Text(localized("Эпизодов \(s.options.compare ? min(s.options.samples,p.episodes) : p.episodes) из \(p.episodes)  ·  Базовых запросов \(s.options.base(p))", "Episodes \(s.options.compare ? min(s.options.samples,p.episodes) : p.episodes) of \(p.episodes)  ·  Base requests \(s.options.base(p))")).fontWeight(.semibold)
                            Text(localized("Разделы EPUB \(p.start)–\(p.end)  ·  Без учёта кеша и дополнительных проверок", "EPUB sections \(p.start)–\(p.end)  ·  Excludes cache hits and extra checks")).font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        if !s.options.compare {
                            Menu(localized("Экспорт", "Export")) {
                                Button(localized("Из разметки guide.json…", "From guide.json…")) { s.exportReviewed() }
                                Button(localized("Добавить индекс в .go7.json…", "Add index to .go7.json…")) { s.exportReviewed(index: true) }
                            }.fixedSize()
                        }
                        Button(localized("Разделы…", "Sections…")) { s.draft = s.options.range; s.showPlan = true }
                    } else if s.loading {
                        ProgressView().controlSize(.small); Text(localized("Читаю структуру EPUB…", "Reading EPUB structure…"))
                    } else if s.book != nil {
                        Button(localized("Сбросить план", "Reset plan")) { s.options.range=RangeOptions(); s.options.window=48000; s.refresh() }
                    } else { Text(localized("Выберите EPUB, чтобы рассчитать объём работы.", "Choose an EPUB to estimate the work.")).foregroundStyle(.secondary) }
                }.frame(maxWidth:.infinity,minHeight:38,alignment:.leading).padding(13)
                    .background(Color.secondary.opacity(0.075),in:RoundedRectangle(cornerRadius:10))
            }.disabled(s.busy)
            if !s.error.isEmpty { Text(s.error).foregroundStyle(.red).textSelection(.enabled).lineLimit(5) }
            if !s.status.isEmpty {
                HStack {
                    if s.busy {ProgressView().controlSize(.small)}
                    Text(s.status).lineLimit(2).truncationMode(.middle).textSelection(.enabled)
                    Spacer()
                    if let url=s.result { Button(localized("Показать в Finder", "Show in Finder")) {NSWorkspace.shared.activateFileViewerSelecting([url])} }
                }
            }
            Divider()
            HStack(spacing:10) {
                Image(systemName:s.options.flash ? "creditcard" : "lock.shield").foregroundStyle(s.options.flash ? Color.orange : accent)
                Text(s.options.flash ? localized("Запросы Flash оплачиваются отдельно.\nПеред отправкой потребуется подтверждение.", "Flash requests incur separate charges.\nYou will confirm before sending.") : localized("Используется ваш аккаунт Codex.\nТекст отправится только после подтверждения.", "Uses your Codex account.\nYou will confirm before sending."))
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
                Spacer()
                if s.busy {
                    Button(localized("Остановить", "Stop")) { s.cancel() }.disabled(s.stopping)
                } else {
                    Button(s.options.compare ? localized("Сравнить", "Compare") : localized("Создать справочник", "Create guide")) {s.launch()}
                        .buttonStyle(.borderedProminent).controlSize(.large)
                        .disabled(s.plan == nil || s.loading || (s.options.compare && s.options.models.count < 2))
                }
            }
        }.padding(24).frame(width:640).fixedSize(horizontal:false,vertical:true).tint(accent)
        .onChange(of:s.options.language) { _,_ in s.refresh() }
        .onChange(of:s.options.window) { _,_ in s.refresh() }
        .onChange(of:s.options) { _,_ in s.result=nil; s.status=""; if s.plan != nil {s.error=""} }
        .sheet(isPresented:$s.showPlan) {
            if let plan = s.plan { RangeView(session:s,plan:plan,range:$s.draft) }
        }
    }
}

struct RangeView: View {
    @ObservedObject var session: Session
    let plan: Plan
    @Binding var range: RangeOptions
    var body: some View {
        let start = range.start ?? plan.start
        let end = range.end ?? plan.end
        VStack(alignment:.leading,spacing:14) {
            Text(localized("Разделы и персонажи", "Sections and characters")).font(.title2.bold())
            if let file = range.edits {
                Text(localized("Границы и режим персонажей задаёт файл правок.", "The edits file controls boundaries and character identification.")).foregroundStyle(.secondary)
                Text(file.path).lineLimit(2).truncationMode(.middle)
                Button(localized("Убрать файл", "Remove file")) { range=RangeOptions() }
                Spacer()
            } else {
                Text(localized("Укажите первый и последний разделы повествования. Исключите аннотацию и материалы после книги.", "Choose the first and last sections of the story. Exclude blurbs and end matter.")).foregroundStyle(.secondary)
                List(plan.sections) { row in
                    HStack {
                        Text("\(row.number)").monospacedDigit().frame(width:36)
                        Text(row.title.isEmpty ? localized("Без названия", "Untitled") : row.title).lineLimit(1)
                        Spacer()
                        Button(localized("Начало", "Start")) { range.start=row.number }.disabled(row.number == start)
                        Button(localized("Конец", "End")) { range.end=row.number }.disabled(row.number == end)
                    }.buttonStyle(.borderless).foregroundStyle(row.number >= start && row.number <= end ? Color.primary : Color.secondary)
                }
                HStack {
                    Text(localized("Разделы \(start)–\(end)", "Sections \(start)–\(end)")).bold()
                    Spacer()
                    Picker(localized("Границы сцен", "Scene boundaries"),selection:$range.scenes) {
                        Text(localized("Автоматически", "Automatic")).tag("auto")
                        Text(localized("По разделам", "By section")).tag("sections")
                        Text(localized("По разделителям ⁂", "At ⁂ markers")).tag("markers")
                    }.frame(width:300)
                }
                Toggle(localized("Использовать профессии и устойчивые роли вместо имён", "Use professions and recurring roles as character names"), isOn:$range.roles)
            }
            HStack {
                Button(localized("Файл правок…", "Edits file…")) {
                    let panel=NSOpenPanel()
                    panel.allowedContentTypes = [.json]
                    panel.prompt = localized("Выбрать edits.json", "Choose edits.json")
                    if panel.runModal() == .OK { range=RangeOptions(edits:panel.url) }
                }
                Button(localized("Сохранить план…", "Save plan…")) { session.savePlan() }
                    .disabled(range != session.options.range).help(localized("Сначала примените изменения", "Apply changes first"))
                Button(localized("Сбросить", "Reset")) { session.options.range=RangeOptions(); session.showPlan=false; session.refresh() }
                Spacer()
                Button(localized("Отмена", "Cancel")) { session.showPlan=false }.keyboardShortcut(.cancelAction)
                Button(localized("Применить", "Apply")) {
                    if range.edits == nil {
                        range.start=start
                        range.end=end
                    }
                    session.options.range=range
                    session.showPlan=false
                    session.refresh()
                }.disabled(start>end && range.edits == nil).keyboardShortcut(.defaultAction)
            }
        }.padding(20).frame(width:610,height:500)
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
        Window("Story Guide",id:"main") {
            MainView(s:delegate.session)
        }.windowResizability(.contentSize)
    }
}
