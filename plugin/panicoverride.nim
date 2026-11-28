## Freestanding target: there is no stderr and no OS to report to.
## The plugin signals failures through `extism_error_set`, not through panics.

proc panic*(s: string) {.noinline.} =
  discard

proc rawoutput*(s: string) {.noinline.} =
  discard
