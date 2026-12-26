# error: 7:5: _indent_text of Encoder has the name of a private method of Snakehead's own json.encoder.JSONEncoder, which it would replace: not supported yet
# snakehead: dynamic
import json


class Encoder(json.JSONEncoder):
    def _indent_text(self, a=None):
        return "mine"


print(json.dumps([1], cls=Encoder, indent=2))
