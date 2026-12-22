extends Node2D

var coins: int = 0
var timer: float = 0.0

func refresh():
    get_node("Lang").text = tr("menu.language", {"name": Locale.name(Locale.language)})
    get_node("Coins").text = tr_n("shop.coins", coins)
    get_node("Story").text = tr("story.welcome", "Ana")

func change(step: int):
    var langs = Locale.available
    var i = langs.find(Locale.language)
    Locale.language = langs[(i + step + langs.size()) % langs.size()]
    refresh()

func _ready():
    var start = Locale.language
    print("languages:", Locale.available, " current:", Locale.language)
    refresh()
    # headless check: every language gives a different title and the right plural
    for code in Locale.available:
        Locale.language = code
        print(code, " | ", tr("menu.title"), " | ", tr_n("shop.coins", 1), " | ", tr_n("shop.coins", 5), " | ", tr("nope.missing"))
    Locale.language = "es-MX"
    print("flag file for es-MX: ", Locale.asset("flag.png"))
    Locale.language = "ja"
    print("flag file for ja: ", Locale.asset("flag.png"))
    Locale.language = "ru"
    print("flag file for ru: ", Locale.asset("flag.png"))
    Locale.language = "es-MX"
    print("es-MX falls back to es: ", tr("menu.title"))
    Locale.language = start
    refresh()

func _process(delta):
    timer += delta
    if timer > 0.5:
        timer = 0.0
        coins += 1
        refresh()
    if Input.is_action_just_pressed("ui_right"):
        change(1)
    if Input.is_action_just_pressed("ui_left"):
        change(-1)
    if Input.is_action_just_pressed("ui_cancel"):
        Game.quit()
