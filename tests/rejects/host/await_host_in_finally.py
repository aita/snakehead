# error: 11:13: await inside a try or a with in a finally clause is not supported yet
from mockcore import sleep


async def work() -> None:
    try:
        await sleep(1)
    finally:
        print("cleanup")
        try:
            await sleep(2)
        finally:
            print("inner")
