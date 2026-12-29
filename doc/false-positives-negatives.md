# False positives / false negatives

The ABI check reports two independent columns:

## LINK-IMPORT (ELF undefined imports)
A symbol here is definitely imported by the blob at load time. If a server
PR unexports such a symbol, that NVIDIA version fails to load.
- False positive: essentially none (nm -D shows real undefined symbols).
- False negative: none for dynamic imports; static linking not used.

## RUNTIME-LOOKUP (string candidates)
A symbol here appears as a string literal in the module — it *may* be passed
to dlsym()/LoaderSymbol(). This is a heuristic.
- False positive: YES. A string that happens to match a server symbol name
  but is never actually looked up produces a hit. Must be inspected.
- False negative: YES. A symbol name built at runtime (concatenation, format
  strings) never appears verbatim and evades the strings scan.

Rule: a hit in either column means "keep the symbol / inspect". A clean
result in both columns means "safe to unexport" for the covered versions —
but coverage is only as good as the versions in the reference set.
