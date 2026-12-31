# differs: typed dynamic
# an int fallback of getfloat() becomes a float, without a warning
import configparser
c = configparser.ConfigParser()
c.read_string("[a]\nx=1\n")
print(c.getint("a", "q", fallback=0), c.getfloat("a", "q", fallback=1))
