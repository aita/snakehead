import std_api

# (longer than a call of the program's code may be)
print(len({std_api.Refused: 0, "a": 1, "b": 2, "c": 3, "d": 4, "e": 5, "f": 6, "g": 7, "h": 8, "i": 9, "j": 10}))
print(len({std_api.Refused, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16, 17, 18}))
print({std_api.born(): "born", 1: "one", 2: "", 3: "", 4: "", 5: "", 6: "", 7: "", 8: "", 9: ""}[std_api.born()])
