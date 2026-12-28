extends Menu

# Three things to choose one from: something new, or a level more of what he carries.

const HEAL = 40

var cards = []               # what each one gives: "spark", "boots"...
var waiting = 0              # how many more times there is something to choose

func _ready():
    chosen.connect(self.on_chosen)

func open(chest):
    if not visible:
        Game.paused = true
        visible = true
        $Title.text = "choose.chest" if chest else "choose.level"
        deal()
    else:
        waiting += 1 # two levels at once: the other one comes after this one

func deal():
    cards = some(3)
    for i in 3:
        var card = get_node("Card" + str(i + 1))
        card.visible = i < cards.size()
        if card.visible:
            show_card(card, cards[i])
    picked = $Card1

# What there can be on the cards.
func some(n):
    var hero = Run.hero
    var can = []
    for all in [Things.WEAPONS, Things.HELPS]:
        var carried = 0
        for id in all:
            if id in hero.levels:
                carried += 1
        for id in all:
            var level = hero.levels.get(id, 0)
            if level > 0 and level < Things.last_level(id) or level == 0 and carried < Things.EACH:
                can.append(id)
    can.shuffle()
    return can.slice(0, min(n, can.size())) if can.size() > 0 else ["rest"]

func show_card(card, id):
    if id == "rest":
        card.get_node("Icon").frame = Things.HELPS.soup.icon
        card.get_node("Name").text = "thing.rest"
        card.get_node("Level").text = ""
        card.get_node("About").text = tr("about.rest", {"n": HEAL})
        return
    var level = Run.hero.levels.get(id, 0)
    card.get_node("Icon").frame = Things.about(id).icon
    card.get_node("Name").text = "thing." + id
    card.get_node("Level").text = "choose.new" if level == 0 else tr("hud.level", {"n": level + 1})
    card.get_node("Level").color = "#ffd860" if level == 0 else "#a8c8e8"
    card.get_node("About").text = tr("about." + id) if level == 0 and id in Things.WEAPONS else Things.changes(id, level)

func on_chosen(button):
    var id = cards[int(button.name.substr(4)) - 1]
    if id == "rest":
        Run.hero.heal(HEAL)
    else:
        Run.hero.take(id)
        Run.night.get_node("Hud").show_carried()
    Audio.play("sounds/click.wav")
    if waiting > 0:
        waiting -= 1
        deal()
        return
    visible = false
    Game.paused = false
