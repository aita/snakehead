import sets_api

print(sets_api.LIMIT, sets_api.count)
sets_api.LIMIT = 5
sets_api.SCALE = 2.0
sets_api.TITLE = "second"
sets_api.count += 10
sets_api.names.append("b")
sets_api.best = 4
sets_api.mode = sets_api.Mode("other")
print(sets_api.LIMIT, sets_api.SCALE + 0.5, sets_api.TITLE, sets_api.count, sets_api.names, sets_api.best, sets_api.mode.name)
sets_api.show()
sets_api.best = None
sets_api.LIMIT = 3
setattr(sets_api, "count", 20)
sets_api.more = [1]
print(sets_api.more, sets_api.within(4))
