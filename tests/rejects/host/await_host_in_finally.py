# error: 9:9: await inside a finally clause is not supported yet
from mockcore import sleep


async def work() -> None:
    try:
        await sleep(1)
    finally:
        await sleep(2)
