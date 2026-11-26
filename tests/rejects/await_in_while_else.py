# error: 7:11: a yield or await in the condition of a while with an else clause is not supported
async def more() -> bool:
    return False


async def loop() -> None:
    while await more():
        print("again")
    else:
        print("done")
