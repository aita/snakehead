def helper(x):
    return [x] * 2


def register(app):
    return app.add("inner", lambda x: {x: helper(x)})
