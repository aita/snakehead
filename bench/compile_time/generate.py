# SPDX-License-Identifier: MIT
"""One program of a chosen size in Python, Go and Rust, to time their compilers.

    python bench/compile_time/generate.py LINES DIR

DIR/typed and DIR/untyped get the Python, with type hints and without; DIR/go and DIR/rust the same shape
written as one would there. LINES counts the typed Python. A module holds 10 units; a unit is a class, a class
derived from it with an overridden method, and functions with loops, a list of both classes, a dict and an f-string,
which call functions of the module itself and of two earlier modules. Names and constants differ between units.
Every program prints the same number.
"""
from __future__ import annotations

import re
import sys
from pathlib import Path

UNITS = 10   # in a module

PYTHON = '''
class Item@U@:
    def __init__(self, x: int, y: float, name: str) -> None:
        self.x = x
        self.y = y
        self.name = name
        self.seen: list[int] = []

    def area(self) -> float:
        return self.y * @K@.5 + 1.0

    def step(self, n: int) -> int:
        total = @K@
        for i in range(n):
            if i % 3 == 0:
                total += self.x * i
            else:
                total += i
            if total > 1000:
                total %= 997
        self.seen.append(total)
        return total

    def label(self) -> str:
        return f"{self.name}:{self.x}"

    def last(self) -> int:
        if len(self.seen) == 0:
            return @K@
        return self.seen[len(self.seen) - 1]


class Special@U@(Item@U@):
    def __init__(self, x: int, y: float, name: str, more: int) -> None:
        super().__init__(x, y, name)
        self.more = more

    def step(self, n: int) -> int:
        total = self.more
        i = 0
        while i < n:
            total = (total * 31 + self.x) % 10007
            i += 1
        self.seen.append(total)
        return total


def scale_@U@(value: int, by: int) -> int:
    if value > by:
        return value * @K@ % 8191
    return value + by


def make_@U@(n: int) -> list[Item@U@]:
    items: list[Item@U@] = []
    for i in range(n):
        if i % 2 == 0:
            items.append(Item@U@(i + @K@, 1.5, "item"))
        else:
            items.append(Special@U@(i, 2.5, "special", @K@))
    return items


def count_@U@(items: list[Item@U@]) -> dict[str, int]:
    counts: dict[str, int] = {}
    for item in items:
        key = item.label()
        if key in counts:
            counts[key] += item.last()
        else:
            counts[key] = item.step(7)
    return counts


def run_@U@(n: int) -> int:
    items = make_@U@(n)
    total = 0
    area = 0.0
    for item in items:
        total += item.step(n)
        area += item.area()
    counts = count_@U@(items)
    for key, value in counts.items():
        total += value + len(key)
    if area > 1e9:
        total += 1
    total += @A@scale_@V@(total, @K@)
    total += @B@scale_@W@(total, n)
    return total % 1000003
'''

GO = '''
type Any@U@ interface {
	Area() float64
	Step(n int) int
	Label() string
	Last() int
}

type Item@U@ struct {
	x    int
	y    float64
	name string
	seen []int
}

func NewItem@U@(x int, y float64, name string) *Item@U@ {
	return &Item@U@{x: x, y: y, name: name}
}

func (s *Item@U@) Area() float64 {
	return s.y*@K@.5 + 1.0
}

func (s *Item@U@) Step(n int) int {
	total := @K@
	for i := 0; i < n; i++ {
		if i%3 == 0 {
			total += s.x * i
		} else {
			total += i
		}
		if total > 1000 {
			total %= 997
		}
	}
	s.seen = append(s.seen, total)
	return total
}

func (s *Item@U@) Label() string {
	return fmt.Sprintf("%s:%d", s.name, s.x)
}

func (s *Item@U@) Last() int {
	if len(s.seen) == 0 {
		return @K@
	}
	return s.seen[len(s.seen)-1]
}

type Special@U@ struct {
	Item@U@
	more int
}

func NewSpecial@U@(x int, y float64, name string, more int) *Special@U@ {
	return &Special@U@{Item@U@{x: x, y: y, name: name}, more}
}

func (s *Special@U@) Step(n int) int {
	total := s.more
	i := 0
	for i < n {
		total = (total*31 + s.x) % 10007
		i += 1
	}
	s.seen = append(s.seen, total)
	return total
}

func Scale@U@(value int, by int) int {
	if value > by {
		return value * @K@ % 8191
	}
	return value + by
}

func Make@U@(n int) []Any@U@ {
	items := []Any@U@{}
	for i := 0; i < n; i++ {
		if i%2 == 0 {
			items = append(items, NewItem@U@(i+@K@, 1.5, "item"))
		} else {
			items = append(items, NewSpecial@U@(i, 2.5, "special", @K@))
		}
	}
	return items
}

func Count@U@(items []Any@U@) map[string]int {
	counts := map[string]int{}
	for _, item := range items {
		key := item.Label()
		if _, ok := counts[key]; ok {
			counts[key] += item.Last()
		} else {
			counts[key] = item.Step(7)
		}
	}
	return counts
}

func Run@U@(n int) int {
	items := Make@U@(n)
	total := 0
	area := 0.0
	for _, item := range items {
		total += item.Step(n)
		area += item.Area()
	}
	counts := Count@U@(items)
	for key, value := range counts {
		total += value + len(key)
	}
	if area > 1e9 {
		total += 1
	}
	total += @A@Scale@V@(total, @K@)
	total += @B@Scale@W@(total, n)
	return total % 1000003
}
'''

RUST = '''
pub trait Any@U@ {
    fn area(&self) -> f64;
    fn step(&mut self, n: i64) -> i64;
    fn label(&self) -> String;
    fn last(&self) -> i64;
}

pub struct Item@U@ {
    x: i64,
    y: f64,
    name: String,
    seen: Vec<i64>,
}

impl Item@U@ {
    pub fn new(x: i64, y: f64, name: &str) -> Self {
        Self { x, y, name: name.to_string(), seen: Vec::new() }
    }
}

impl Any@U@ for Item@U@ {
    fn area(&self) -> f64 {
        self.y * @K@.5 + 1.0
    }

    fn step(&mut self, n: i64) -> i64 {
        let mut total = @K@;
        for i in 0..n {
            if i % 3 == 0 {
                total += self.x * i;
            } else {
                total += i;
            }
            if total > 1000 {
                total %= 997;
            }
        }
        self.seen.push(total);
        total
    }

    fn label(&self) -> String {
        format!("{}:{}", self.name, self.x)
    }

    fn last(&self) -> i64 {
        if self.seen.is_empty() {
            return @K@;
        }
        self.seen[self.seen.len() - 1]
    }
}

pub struct Special@U@ {
    base: Item@U@,
    more: i64,
}

impl Special@U@ {
    pub fn new(x: i64, y: f64, name: &str, more: i64) -> Self {
        Self { base: Item@U@::new(x, y, name), more }
    }
}

impl Any@U@ for Special@U@ {
    fn area(&self) -> f64 {
        self.base.area()
    }

    fn step(&mut self, n: i64) -> i64 {
        let mut total = self.more;
        let mut i = 0;
        while i < n {
            total = (total * 31 + self.base.x) % 10007;
            i += 1;
        }
        self.base.seen.push(total);
        total
    }

    fn label(&self) -> String {
        self.base.label()
    }

    fn last(&self) -> i64 {
        self.base.last()
    }
}

pub fn scale_@U@(value: i64, by: i64) -> i64 {
    if value > by {
        return value * @K@ % 8191;
    }
    value + by
}

pub fn make_@U@(n: i64) -> Vec<Box<dyn Any@U@>> {
    let mut items: Vec<Box<dyn Any@U@>> = Vec::new();
    for i in 0..n {
        if i % 2 == 0 {
            items.push(Box::new(Item@U@::new(i + @K@, 1.5, "item")));
        } else {
            items.push(Box::new(Special@U@::new(i, 2.5, "special", @K@)));
        }
    }
    items
}

pub fn count_@U@(items: &mut [Box<dyn Any@U@>]) -> HashMap<String, i64> {
    let mut counts: HashMap<String, i64> = HashMap::new();
    for item in items.iter_mut() {
        let key = item.label();
        if let Some(value) = counts.get_mut(&key) {
            *value += item.last();
        } else {
            counts.insert(key, item.step(7));
        }
    }
    counts
}

pub fn run_@U@(n: i64) -> i64 {
    let mut items = make_@U@(n);
    let mut total = 0;
    let mut area = 0.0;
    for item in items.iter_mut() {
        total += item.step(n);
        area += item.area();
    }
    let counts = count_@U@(&mut items);
    for (key, value) in &counts {
        total += value + key.len() as i64;
    }
    if area > 1e9 {
        total += 1;
    }
    total += @A@scale_@V@(total, @K@);
    total += @B@scale_@W@(total, n);
    total % 1000003
}
'''


def untyped(text: str) -> str:
    text = re.sub(r"\) -> [^:\n]+:\n", "):\n", text)
    text = re.sub(r"(\w+): (?:int|float|str|list\[\w+\]|dict\[\w+, \w+\])(?=[,)])", r"\1", text)
    return re.sub(r"^(\s+[\w.]+): (?:list|dict)\[.*?\] = ", r"\1 = ", text, flags=re.M)


def earlier(m: int, k: int) -> int:
    """The module a unit of module m calls beside its own (m itself for the first)."""
    return max(0, m - k)


def main(lines: int, out: Path) -> None:
    modules = max(1, round(lines / (UNITS * PYTHON.count("\n") + 6)))
    for d in ("typed", "untyped", "go", "rust/src"):
        (out / d).mkdir(parents=True, exist_ok=True)

    def unit(text: str, m: int, u: int, call: str) -> str:
        n = m * UNITS + u
        a, b = earlier(m, 1), earlier(m, 7)
        to = [f"{a * UNITS + u}", f"{b * UNITS + (u * 3) % UNITS}"]
        for name, value in (("@U@", str(n)), ("@V@", to[0]), ("@W@", to[1]), ("@K@", str(n % 89 + 3)),
                            ("@A@", "" if a == m else call.format(a)), ("@B@", "" if b == m else call.format(b))):
            text = text.replace(name, value)
        return text

    for m in range(modules):
        used = sorted({earlier(m, 1), earlier(m, 7)} - {m})
        text = f'"""Part {m}."""\n' + "".join(f"import part{x}\n" for x in used) + "\n"
        text += "\n".join(unit(PYTHON, m, u, "part{}.") for u in range(UNITS))
        (out / "typed" / f"part{m}.py").write_text(text)
        (out / "untyped" / f"part{m}.py").write_text(untyped(text))
        (out / "go" / f"part{m}").mkdir(exist_ok=True)
        text = f"package part{m}\n\nimport (\n\t\"fmt\"\n" + "".join(f'\t"program/part{x}"\n' for x in used) + ")\n"
        (out / "go" / f"part{m}" / f"part{m}.go").write_text(text + "".join(unit(GO, m, u, "part{}.") for u in range(UNITS)))
        text = "use std::collections::HashMap;\n" + "".join(f"use crate::part{x};\n" for x in used)
        (out / "rust/src" / f"part{m}.rs").write_text(text + "".join(unit(RUST, m, u, "part{}::") for u in range(UNITS)))
    parts = range(modules)
    runs = [(m, m * UNITS + u) for m in parts for u in range(UNITS)]
    text = "".join(f"import part{m}\n" for m in parts) + "\n\ndef main() -> None:\n    total = 0\n"
    text += "".join(f"    total += part{m}.run_{n}(9)\n" for m, n in runs) + '    print(total)\n\n\nif __name__ == "__main__":\n    main()\n'
    (out / "typed" / "program.py").write_text(text)
    (out / "untyped" / "program.py").write_text(untyped(text))
    (out / "go" / "go.mod").write_text("module program\n\ngo 1.21\n")
    (out / "go" / "main.go").write_text("package main\n\nimport (\n\t\"fmt\"\n" + "".join(f'\t"program/part{m}"\n' for m in parts)
                                        + ")\n\nfunc main() {\n\ttotal := 0\n" + "".join(f"\ttotal += part{m}.Run{n}(9)\n" for m, n in runs)
                                        + "\tfmt.Println(total)\n}\n")
    (out / "rust" / "Cargo.toml").write_text('[package]\nname = "program"\nversion = "0.1.0"\nedition = "2021"\n')
    (out / "rust/src" / "main.rs").write_text("".join(f"mod part{m};\n" for m in parts) + "\nfn main() {\n    let mut total = 0;\n"
                                              + "".join(f"    total += part{m}::run_{n}(9);\n" for m, n in runs)
                                              + '    println!("{}", total);\n}\n')


if __name__ == "__main__":
    main(int(sys.argv[1]), Path(sys.argv[2]))
