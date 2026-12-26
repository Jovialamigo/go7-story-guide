"""Capabilities describe exported data, never the selected model or build flags."""
VERSION = "1.6.1"
FIELDS = ("generator_version", "features")


def features(guide):
    found, people, identities = set(), set(), set()
    world = set()
    for step in guide["steps"]:
        world.update(item["id"] for item in step.get("world", []))
        for field, name in (("recap", "recaps"), ("world", "world"),
                            ("bridges", "plot_links"), ("story", "story_context"),
                            ("relations", "relationships")):
            if step.get(field):
                found.add(name)
        for card in step["changes"]:
            pid = card["id"]
            if step.get("encounter") is True:
                if pid not in people:
                    found.add("early_cards")
                if card.get("current", "").strip():
                    found.add("incremental_history")
            people.add(pid)
            if card.get("identity", "").strip():
                identities.add(pid)
            if card.get("links"):
                found.add("relationships")
    if world and world.issubset(guide.get("introductions", {})):
        found.add("world_introductions")
    if people:
        found.add("characters")
        if identities == people:
            found.add("identity")
        # False is an explicit decision to hide a character in strict mode.
        if people.issubset(guide.get("introductions", {})):
            found.add("strict_spoilers")
    index = guide.get("mentions")
    if (isinstance(index, dict) and index.get("version") == 1
            and isinstance(index.get("points"), list) and index["points"]
            and isinstance(index.get("terms"), dict)):
        found.add("mentions")
        if isinstance(index.get("signals"), dict) and isinstance(index.get("temporal"), list):
            found.add("mention_context")
    return sorted(found)


def stamp(guide):
    # Keep the digest inside the first 512 bytes used for edition discovery.
    header = {k: guide[k] for k in ("format", "version", "sha256")}
    header.update(generator_version=VERSION, features=features(guide))
    header.update((k, v) for k, v in guide.items() if k not in header)
    return header
