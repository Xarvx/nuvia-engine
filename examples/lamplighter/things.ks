extends Node

# All that the lamplighter can carry. Each list says how it is at each of its levels: to change how the game is played, this
# is the place. It is a global (autoload.Things in project.nuvia).

# What burns, rings or blows. Its node is in Hero/Weapons, with the same name.
const WEAPONS = {
    "spark": {
        "icon": 0,
        "count":   [1, 2, 2, 3, 3, 4, 4, 6],
        "damage":  [10, 10, 13, 13, 17, 17, 22, 26],
        "every":   [0.9, 0.9, 0.85, 0.8, 0.75, 0.7, 0.65, 0.55],
        "through": [1, 1, 1, 2, 2, 2, 3, 3],
    },
    "fireflies": {
        "icon": 1,
        "count":   [2, 3, 3, 4, 4, 5, 6, 8],
        "damage":  [6, 6, 8, 8, 11, 11, 13, 17],
        "size":    [46, 46, 52, 52, 60, 60, 68, 76],
    },
    "bell": {
        "icon": 2,
        "damage":  [12, 16, 16, 22, 22, 30, 30, 42],
        "size":    [72, 72, 86, 86, 100, 100, 116, 132],
        "every":   [3.2, 3.0, 3.0, 2.7, 2.7, 2.4, 2.2, 1.8],
    },
    "flask": {
        "icon": 3,
        "count":   [1, 1, 2, 2, 2, 3, 3, 4],
        "damage":  [5, 7, 7, 9, 9, 12, 12, 16],
        "size":    [34, 34, 38, 38, 44, 44, 50, 56],
        "every":   [3.4, 3.4, 3.4, 3.1, 3.1, 2.8, 2.8, 2.4],
        "lasts":   [2.5, 2.5, 3.0, 3.0, 3.5, 3.5, 4.0, 4.5],
    },
    "lightning": {
        "icon": 4,
        "count":   [2, 2, 3, 3, 4, 5, 6, 8],
        "damage":  [18, 24, 24, 32, 32, 40, 48, 60],
        "size":    [26, 26, 26, 30, 30, 34, 34, 40],
        "every":   [2.6, 2.6, 2.5, 2.4, 2.3, 2.2, 2.0, 1.7],
    },
    "crescent": {
        "icon": 5,
        "count":   [1, 1, 2, 2, 2, 3, 3, 4],
        "damage":  [14, 19, 19, 24, 24, 30, 36, 46],
        "every":   [2.2, 2.2, 2.1, 2.0, 1.9, 1.8, 1.7, 1.4],
    },
    "lantern": {
        "icon": 6,
        "damage":  [3, 4, 4, 6, 6, 8, 10, 13],
        "size":    [48, 48, 56, 56, 66, 66, 76, 90],
    },
    "wind": {
        "icon": 7,
        "damage":  [8, 11, 11, 15, 15, 20, 24, 30],
        "size":    [70, 70, 82, 82, 96, 96, 110, 128],
        "every":   [2.4, 2.3, 2.2, 2.1, 2.0, 1.8, 1.6, 1.3],
    },
}

# What helps him, in hundredths more than he has without it. "guard" is what each blow loses.
const HELPS = {
    "boots":  {"icon": 8,  "speed":  [8, 16, 24, 32, 40]},
    "soup":   {"icon": 9,  "life":   [20, 40, 60, 80, 100]},
    "magnet": {"icon": 10, "pull":   [35, 70, 110, 150, 200]},
    "watch":  {"icon": 11, "haste":  [9, 18, 28, 39, 50]},
    "cloak":  {"icon": 12, "guard":  [1, 2, 3, 4, 5]},
    "oil":    {"icon": 13, "power":  [12, 24, 36, 48, 60]},
    "candle": {"icon": 14, "reach":  [10, 20, 30, 40, 50]},
    "book":   {"icon": 15, "learns": [10, 20, 30, 40, 50]},
}

const EACH = 5 # of each kind, the most that he carries

func about(id):
    return WEAPONS[id] if id in WEAPONS else HELPS[id]

func last_level(id):
    return 8 if id in WEAPONS else 5

# What a level more changes: "Damage 10 > 13", one for each thing that is not as it was.
func changes(id, level):
    var said = []
    var all = about(id)
    for what in all:
        if what == "icon" or level > 0 and all[what][level] == all[what][level - 1]:
            continue
        var now = all[what][level]
        if id in HELPS:
            said.append(tr("what." + what, {"n": now}))
        elif level > 0:
            said.append(tr("what." + what) + " " + str(all[what][level - 1]) + " → " + str(now))
    return said.join("  ·  ")
