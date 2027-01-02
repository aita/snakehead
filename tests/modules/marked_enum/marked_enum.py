"""The member an importer gives is the class's own there: Entry takes it (mode = "python" in [build], no marker in a file)."""

from kinds import Entry, Kind, entry

for e in (Entry("a", Kind.DEBIT), entry("b", "CREDIT")):
    print(e.name, e.kind, e.kind.sign, e.kind is Kind.DEBIT, e.kind in (Kind.CREDIT,), isinstance(e.kind, Kind))
print([k.name for k in Kind], entry("c", "DEBIT").kind is Entry("d", Kind.DEBIT).kind)
