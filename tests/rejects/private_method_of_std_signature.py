# error: 15:5: _rest of Log has the name of a private method of Snakehead's own lzma.LZMAFile, which it would replace: not supported yet
import lzma


class File(lzma.LZMAFile):
    def _check_not_closed(self) -> None:
        pass


class Log(File):
    def name_of(self) -> str:
        return "log"

    # (of a class above LZMAFile here, and with another signature)
    def _rest(self, a: int) -> int:
        return a
