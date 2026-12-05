"""The launch package: built whole (`snakehead build tests/modules/mainpkg/launch`), run by
CPython as `python -m launch`, which imports the package (this file) before it runs
__main__.py, also when __main__.py imports nothing of it."""
print("launch: __init__ runs first")
STEPS: list[str] = ["init"]
