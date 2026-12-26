class Resource:
    def __del__(self) -> None:
        print("released")


Resource()
