# differs: typed dynamic
# an int fallback of get(): an error, or a TypeError as it runs
import configparser
c = configparser.ConfigParser()
c.read_string("[a]\nx=1\n")
print(c.get("a", "q", fallback=7))
