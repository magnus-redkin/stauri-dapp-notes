## The smallest JSON reader the notebook needs.
##
## Nim's `std/json` raises, and this target has no exception support: the
## standalone runtime has neither setjmp nor the symbols `--exceptions:goto`
## asks for. Instead of patching the compiler's runtime, the plugin scans the
## two shapes it actually sees — objects from the interface and the array of
## notes the host returns — and never raises. A malformed input simply yields
## nothing, and the host is the one that rejects it.

proc lowerAscii(c: char): char {.inline.} =
  if c in {'A'..'Z'}: char(ord(c) + 32) else: c

proc containsSub*(haystack, needle: string): bool =
  ## Plain substring search: `strutils` is not used here, so the plugin keeps to
  ## the pieces of the runtime this target can actually link.
  if needle.len == 0: return true
  if needle.len > haystack.len: return false
  for i in 0 .. haystack.len - needle.len:
    var same = true
    for j in 0 ..< needle.len:
      if haystack[i + j] != needle[j]:
        same = false
        break
    if same: return true

proc toLower*(s: string): string =

  result = newString(s.len)
  for i in 0 ..< s.len:
    result[i] = lowerAscii(s[i])

proc isWs(c: char): bool {.inline.} =
  c in {' ', '\t', '\n', '\r'}

proc skipWs(s: string, i: int): int =
  result = i
  while result < s.len and isWs(s[result]):
    result += 1

proc hexVal(c: char): int =
  case c
  of '0'..'9': ord(c) - ord('0')
  of 'a'..'f': ord(c) - ord('a') + 10
  of 'A'..'F': ord(c) - ord('A') + 10
  else: -1

proc addUtf8(dst: var string, code: int) =
  if code < 0x80:
    dst.add(char(code))
  elif code < 0x800:
    dst.add(char(0xC0 or (code shr 6)))
    dst.add(char(0x80 or (code and 0x3F)))
  else:
    dst.add(char(0xE0 or (code shr 12)))
    dst.add(char(0x80 or ((code shr 6) and 0x3F)))
    dst.add(char(0x80 or (code and 0x3F)))

proc scanString(s: string, start: int): tuple[value: string, next: int] =
  ## `start` is the opening quote; `next` is one past the closing quote, or
  ## `s.len` when the string is unterminated.
  var i = start + 1
  result.value = ""
  while i < s.len:
    let c = s[i]
    if c == '"':
      result.next = i + 1
      return
    if c == '\\' and i + 1 < s.len:
      let e = s[i + 1]
      case e
      of '"', '\\', '/': result.value.add(e); i += 2
      of 'b': result.value.add('\b'); i += 2
      of 'f': result.value.add('\f'); i += 2
      of 'n': result.value.add('\n'); i += 2
      of 'r': result.value.add('\r'); i += 2
      of 't': result.value.add('\t'); i += 2
      of 'u':
        var code = 0
        var ok = i + 5 < s.len
        if ok:
          for k in 1..4:
            let h = hexVal(s[i + 1 + k])
            if h < 0: ok = false
            else: code = code * 16 + h
        if ok:
          addUtf8(result.value, code)
          i += 6
        else:
          i += 2
      else: i += 2
    else:
      result.value.add(c)
      i += 1
  result.next = s.len

proc skipValue(s: string, start: int): int =
  ## One past the end of the JSON value starting at `start`.
  var i = skipWs(s, start)
  if i >= s.len: return s.len
  case s[i]
  of '"':
    scanString(s, i).next
  of '{', '[':
    var depth = 0
    while i < s.len:
      case s[i]
      of '"': i = scanString(s, i).next
      of '{', '[': inc depth; inc i
      of '}', ']':
        dec depth
        inc i
        if depth == 0: return i
      else: inc i
    s.len
  else:
    while i < s.len and s[i] notin {',', '}', ']', ' ', '\t', '\n', '\r'}:
      inc i
    i

proc findKeyString*(s: string, key: string): string =
  ## The string value of a top-level `key`, or `""`.
  var i = skipWs(s, 0)
  if i >= s.len or s[i] != '{': return ""
  inc i
  while i < s.len:
    i = skipWs(s, i)
    if i >= s.len or s[i] == '}': return ""
    if s[i] != '"': return ""
    let name = scanString(s, i)
    i = skipWs(s, name.next)
    if i >= s.len or s[i] != ':': return ""
    i = skipWs(s, i + 1)
    if i < s.len and s[i] == '"':
      let value = scanString(s, i)
      if name.value == key:
        return value.value
      i = skipWs(s, value.next)
    else:
      i = skipWs(s, skipValue(s, i))
    if i < s.len and s[i] == ',': inc i

proc findKeyBool*(s: string, key: string): bool =
  ## Whether the top-level `key` is literally `true`.
  var i = skipWs(s, 0)
  if i >= s.len or s[i] != '{': return false
  inc i
  while i < s.len:
    i = skipWs(s, i)
    if i >= s.len or s[i] == '}': return false
    if s[i] != '"': return false
    let name = scanString(s, i)
    i = skipWs(s, name.next)
    if i >= s.len or s[i] != ':': return false
    i = skipWs(s, i + 1)
    if name.value == key:
      return s.len - i >= 4 and s[i ..< i + 4] == "true"
    i = skipWs(s, skipValue(s, i))
    if i < s.len and s[i] == ',': inc i

proc arrayElements*(s: string): seq[string] =
  ## Raw text of every element of a top-level array.
  result = @[]
  var i = skipWs(s, 0)
  if i >= s.len or s[i] != '[': return
  inc i
  while i < s.len:
    i = skipWs(s, i)
    if i >= s.len or s[i] == ']': return
    let stop = skipValue(s, i)
    result.add(s[i ..< stop])
    i = skipWs(s, stop)
    if i < s.len and s[i] == ',':
      inc i
    else:
      return

proc isObject*(s: string): bool =
  var first = skipWs(s, 0)
  if first >= s.len or s[first] != '{': return false
  var last = s.len - 1
  while last > first and isWs(s[last]):
    last -= 1
  last > first and s[last] == '}'

proc joinArray*(elements: seq[string]): string =
  result = "["
  for i, e in elements:
    if i > 0: result.add(",")
    result.add(e)
  result.add("]")
