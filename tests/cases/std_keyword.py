# keyword, against CPython.
import keyword

print(keyword.kwlist)
print(keyword.softkwlist)
for word in ["if", "If", "match", "_", "print", "None", "", "yield"]:
    print(word, keyword.iskeyword(word), keyword.issoftkeyword(word))
