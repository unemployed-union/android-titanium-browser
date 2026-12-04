import collections
import re
import sys

path, result = sys.argv[1:]
error = re.compile(
    r"(?i)(?:^\s*(?:FAILED\b|(?:fatal |CMake )?error\s*[:\[]|"
    r"build failed\b|Traceback \(most recent call last\):|"
    r"ninja: (?:error:|build stopped)|Stopped at line )|"
    r":\d+(?::\d+)?: (?:fatal )?error:|"
    r"\b(?:ld\.lld|clang(?:\+\+)?|javac): (?:fatal )?error:|"
    r"\b(?:OutOfMemoryError|No space left on device|CANNOT LINK EXECUTABLE)\b|"
    r"\b(?:FAILED|ERROR)\s+(?:CXX|CC|LINK|ACTION|RUST|JAVA|JAVAC|APK|R8|D8)\b)"
)
warning = re.compile(r"^\s*(?:warning:|WARNING\b)|:\d+(?::\d+)?: warning:")
ansi = re.compile(r"\x1b\[[0-?]*[ -/]*[@-~]")
previous = collections.deque(maxlen=3)
tail = collections.deque(maxlen=8)
excerpts = {}
show_until = count = 0

print(f"Build exit: {result}\nLog: {path}")
with open(path, encoding="utf-8", errors="replace") as log:
    for number, raw in enumerate(log, 1):
        line = ansi.sub("", raw.rstrip())[:650]
        if not line.strip():
            continue
        tail.append(line)
        if error.search(line) and not warning.search(line):
            count += 1
            if count <= 5:
                excerpts.update(previous)
                show_until = number + 5
        if number <= show_until:
            excerpts[number] = line
        previous.append((number, line))

if excerpts:
    last = 0
    for number, line in sorted(excerpts.items()):
        if last and number > last + 1:
            print("...")
        print(f"{number}: {line}")
        last = number
    if count > 5:
        print(f"Showing the first 5 of {count} matching diagnostics.")
elif result not in {"0", "running"}:
    print("Build failed without a recognized diagnostic. Last log lines:")
    print("\n".join(tail))
else:
    print("No recognized build errors.")
