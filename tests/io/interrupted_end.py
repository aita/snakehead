"""A Ctrl+C while the program's end waits for a thread: a temporary directory is removed nevertheless."""

import os
import tempfile
import threading
import time


def forever() -> None:
    while True:
        time.sleep(0.1)


place = tempfile.TemporaryDirectory()
with open(os.path.join(place.name, "a file"), "w") as f:
    f.write("text")
threading.Thread(target=forever).start()
print("made", os.listdir(place.name), flush=True)
