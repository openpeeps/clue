# Clue - stdlib-only CLI helpers (no kapsis)
#
# (c) 2026 George Lemon | MIT License
#          Made by Humans from OpenPeeps
#          https://github.com/openpeeps/clue
#
# Replaces `pkg/kapsis` display/prompt layer with stdlib-only
# (`std/terminal`) helpers, mirroring `tim/meta/cliutils.nim`.

import std/[os, strutils, tables, terminal, net]

export terminal
export net

# ----------------------------------------------------------------------
# Version (read from `clue.nimble` at compile time)
# ----------------------------------------------------------------------

proc findClueNimble(base: string): string {.compileTime.} =
  for rel in ["../../clue.nimble", "../../../clue.nimble"]:
    let cand = base / rel
    when defined(windows):
      let found = staticExec("cmd /c dir /b /a-d \"" & cand &
        "\" 2>nul").strip()
    else:
      let found = staticExec("ls \"" & cand & "\" 2>/dev/null").strip()
    if found.len > 0:
      return cand
  return ""

proc parseNimbleVersion(content: string): string {.compileTime.} =
  for line in content.splitLines():
    let t = line.strip()
    if t.len == 0 or t[0] == '#':
      continue
    let eq = t.find('=')
    if eq < 0:
      continue
    if t[0 ..< eq].strip() != "version":
      continue
    var v = t[eq + 1 .. ^1].strip()
    if v.len >= 2 and v[0] == '"' and v[^1] == '"':
      v = v[1 .. ^2]
    return v
  return ""

const cliSrcDir = currentSourcePath().parentDir()
const clueNimblePath = findClueNimble(cliSrcDir)

const clueVersion* =
  when clueNimblePath.len > 0:
    parseNimbleVersion(staticRead(clueNimblePath))
  else:
    "unknown"

# ----------------------------------------------------------------------
# Colors
# ----------------------------------------------------------------------

const
  ansiReset = "\e[0m"
  ansiBoldWhite = "\e[1;37m"
  ansiGrey = "\e[90m"
  ansiCyan = "\e[36m"
  ansiGreen = "\e[32m"
  ansiYellow = "\e[33m"
  ansiRed = "\e[31m"
  ansiBlue = "\e[34m"

proc useColor*(): bool =
  getEnv("NO_COLOR") == "" and getEnv("TERM") != "dumb"

proc paint(s, code: string): string =
  if useColor():
    code & s & ansiReset
  else:
    s

proc label*(s: string): string =
  paint(s, ansiBoldWhite)

proc grey*(s: string): string =
  paint(s, ansiGrey)

proc cyan*(s: string): string =
  paint(s, ansiCyan)

proc green*(s: string): string =
  paint(s, ansiGreen)

proc yellow*(s: string): string =
  paint(s, ansiYellow)

proc red*(s: string): string =
  paint(s, ansiRed)

proc blue*(s: string): string =
  paint(s, ansiBlue)

proc errPrefix*(): string =
  paint("error:", ansiRed)

# ----------------------------------------------------------------------
# Span compat (kapsis API, stdlib rendering)
# ----------------------------------------------------------------------

when defined(windows):
  const DefaultTextFg* = fgWhite
else:
  const DefaultTextFg* = fgDefault

type
  Span* = tuple[text: string, fg: ForegroundColor, bg: BackgroundColor,
    indentSize: int, bright: bool]

proc span*(label: string, fg = fgDefault, bg = bgDefault,
    indentSize = 1, bright = false): Span =
  (label, fg, bg, indentSize, bright)

proc cyanSpan*(label: string, indentSize = 1, bright = false): Span =
  (label, fgCyan, bgDefault, indentSize, bright)

proc renderSpans(spans: openArray[Span]) =
  var k = 0
  for sp in spans:
    if k != 0:
      for _ in 0 ..< sp.indentSize:
        write(stdout, " ")
    elif sp.indentSize > 0 and k == 0:
      # First span: kapsis seq-overload writes indent even for k==0,
      # varargs-overload skips it. We normalize: write indent only when
      # caller passed indentSize 0 explicitly for joined styling.
      # For plain `display("  foo")` (string overload below) this is unused.
      discard
    if sp.bg != bgDefault:
      stdout.setBackgroundColor(sp.bg)
    if sp.fg != fgDefault:
      stdout.setForegroundColor(sp.fg, sp.bright)
    write(stdout, sp.text)
    stdout.resetAttributes()
    inc k
  write(stdout, "\n")

proc renderSpanSeq(spans: seq[Span]) =
  for sp in spans:
    for _ in 0 ..< sp.indentSize:
      write(stdout, " ")
    if sp.bg != bgDefault:
      stdout.setBackgroundColor(sp.bg)
    if sp.fg != fgDefault:
      stdout.setForegroundColor(sp.fg, sp.bright)
    write(stdout, sp.text)
    stdout.resetAttributes()
  write(stdout, "\n")

## Plain-string display. Empty string prints a blank line (used as separator).
proc display*(s: string, indent = 0) =
  if indent > 0:
    echo spaces(indent) & s
  else:
    echo s

proc display*(spans: varargs[Span]) =
  renderSpans(spans)

proc display*(spans: seq[Span]) =
  renderSpanSeq(spans)

proc display*(i: int, spans: varargs[Span]) =
  for _ in 0 ..< i:
    write(stdout, " ")
  renderSpans(spans)

proc displayInfo*(x: string) =
  echo paint("Info:", ansiCyan) & " " & x

proc displayInfo*(x: varargs[Span]) =
  var parts = @[span("Info:", fgCyan, indentSize = 0), span(" ", indentSize = 0)]
  for s in x:
    parts.add(s)
  renderSpanSeq(parts)

proc displayInfo*(x: varargs[Span], indentSize: int) =
  var parts = @[span("Info:", fgCyan, indentSize = indentSize), span(" ", indentSize = 0)]
  for s in x:
    parts.add(s)
  renderSpanSeq(parts)

proc displaySuccess*(x: string) =
  echo paint("Success:", ansiGreen) & " " & x

proc displaySuccess*(x: varargs[Span]) =
  var parts = @[span("Success:", fgGreen, indentSize = 0), span(" ", indentSize = 0)]
  for s in x:
    parts.add(s)
  renderSpanSeq(parts)

proc displaySuccess*(x: varargs[Span], indentSize: int) =
  var parts = @[span("Success:", fgGreen, indentSize = indentSize), span(" ", indentSize = 0)]
  for s in x:
    parts.add(s)
  renderSpanSeq(parts)

proc displayWarning*(x: string) =
  echo paint("Warning:", ansiYellow) & " " & x

proc displayWarning*(x: varargs[Span]) =
  var parts = @[span("Warning:", fgYellow, indentSize = 0), span(" ", indentSize = 0)]
  for s in x:
    parts.add(s)
  renderSpanSeq(parts)

proc displayWarning*(x: varargs[Span], indentSize: int) =
  var parts = @[span("Warning:", fgYellow, indentSize = indentSize), span(" ", indentSize = 0)]
  for s in x:
    parts.add(s)
  renderSpanSeq(parts)

proc displayError*(x: string, quitProcess = false) =
  echo paint("Error:", ansiRed) & " " & x
  if quitProcess:
    quit(1)

proc displayError*(x: varargs[Span]) =
  var parts = @[span("Error:", fgRed, indentSize = 0), span(" ", indentSize = 0)]
  for s in x:
    parts.add(s)
  renderSpanSeq(parts)

# ----------------------------------------------------------------------
# Values shim (stdlib replacement for kapsis runtime.Values)
# ----------------------------------------------------------------------

type
  ValueKind* = enum
    vkString, vkBool, vkAny, vkPort

  Value* = object
    case kind*: ValueKind
    of vkString:
      s*: string
    of vkBool:
      b*: bool
    of vkAny:
      a*: string
    of vkPort:
      p*: Port

  ValuesTable* = OrderedTable[string, Value]
  Values* = ref ValuesTable

var extras*: seq[string]
  ## Flags unknown to the CLI definition, collected during parsing.
  ## Forwarded to the Nim compiler by build/test/install paths.

proc newValues*(): Values =
  new(result)
  result[] = initOrderedTable[string, Value]()

proc has*(values: Values, key: string): bool =
  values[] .hasKey(key)

proc get*(values: Values, key: string): Value =
  if values[].hasKey(key):
    return values[][key]
  displayError("Missing required argument: " & key, quitProcess = true)
  # unreachable; keeps compiler happy
  Value(kind: vkString, s: "")

proc getStr*(v: Value): string =
  case v.kind
  of vkString: v.s
  of vkAny: v.a
  of vkBool: $v.b
  of vkPort: $v.p.int

proc getBool*(v: Value): bool =
  case v.kind
  of vkBool: v.b
  of vkString: v.s.toLowerAscii in ["true", "1", "yes", "y", "on"]
  of vkAny: v.a.toLowerAscii in ["true", "1", "yes", "y", "on"]
  of vkPort: false

proc getAny*(v: Value): string =
  case v.kind
  of vkAny: v.a
  of vkString: v.s
  of vkBool: $v.b
  of vkPort: $v.p.int

proc getPort*(v: Value): Port =
  case v.kind
  of vkPort: v.p
  of vkString, vkAny:
    let raw = if v.kind == vkString: v.s else: v.a
    try:
      Port(raw.strip().parseInt())
    except ValueError:
      displayError("Invalid port: " & raw, quitProcess = true)
      Port(0)
  of vkBool:
    displayError("Invalid port value", quitProcess = true)
    Port(0)

proc setStr*(values: Values, key, val: string) =
  values[][key] = Value(kind: vkString, s: val)

proc setBool*(values: Values, key: string, val = true) =
  values[][key] = Value(kind: vkBool, b: val)

proc setAny*(values: Values, key, val: string) =
  values[][key] = Value(kind: vkAny, a: val)

proc setPort*(values: Values, key: string, val: Port) =
  values[][key] = Value(kind: vkPort, p: val)

# ----------------------------------------------------------------------
# Prompts (blocking stdin reads, no external deps)
# ----------------------------------------------------------------------

proc prompt*(label: string, default = ""): string =
  var q = label.strip()
  if default.len > 0:
    q = q & " (" & default & ")"
  if not (q.endsWith(":") or q.endsWith("?")):
    q.add(":")
  stdout.write(q & " ")
  stdout.flushFile()
  try:
    let input = stdin.readLine().strip()
    result = if input.len > 0: input else: default
  except EOFError, IOError:
    quit()

proc promptSecret*(label: string, required = true): string =
  echo label.strip()
  try:
    result = readPasswordFromStdin().strip()
  except EOFError, IOError:
    result = ""
  if result.len == 0 and required:
    return promptSecret(label, required = true)

proc promptConfirm*(label: string): bool =
  while true:
    let answer = prompt(label).strip()
    case answer
    of "true", "1", "yes", "True", "TRUE", "YES", "Yes", "y", "Y":
      return true
    of "false", "0", "no", "False", "FALSE", "NO", "No", "n", "N":
      return false
    else:
      discard

proc eraseSelection(answersLen: int) =
  for i in 0 ..< answersLen:
    eraseLine(stdout)
    cursorDown(stdout)
  cursorUp(stdout, answersLen + 1)
  eraseLine(stdout)
  showCursor(stdout)

proc promptInteractive*(question: string, answers: openArray[string],
    width: Positive = 80, activeIcon = " "): int =
  assert question.len > 0, "Question must not be empty"
  assert answers.len > 0, "There must be at least one possible answer"
  stdout.styledWriteLine(styleBright, question)
  var
    current = 0
    selected = false
  for arg in answers:
    stdout.write "\n"
  cursorUp(stdout, answers.len)
  hideCursor(stdout)
  while not selected:
    when defined(windows):
      setForegroundColor(fgWhite)
    else:
      setForegroundColor(fgDefault)
    for i, arg in answers:
      if i == current:
        stdout.styledWrite(activeIcon & " " & arg, {styleBright, styleUnderscore})
      else:
        stdout.styledWrite("   " & arg, {styleDim})
      cursorBackward(stdout, arg.len + 4)
      cursorDown(stdout)
    cursorUp(stdout, answers.len)
    resetAttributes(stdout)
    flushFile(stdout)
    while true:
      case getch():
      of '\t', '\x1B':
        current = (current + 1) mod answers.len
        break
      of '\r', ' ':
        selected = true
        break
      of '\3':
        for i in 0 ..< answers.len:
          eraseLine(stdout)
        cursorUp(stdout)
        eraseLine(stdout)
        showCursor(stdout)
        return -1
      else: discard
  eraseSelection(answers.len)
  result = current
