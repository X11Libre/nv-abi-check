# False positives / false negatives

## undefined-import

An exact undefined dynamic-symbol entry means the ELF object imports that
symbol. If the server stops exporting it, the module may fail to load or
resolve. Names and symbol-version suffixes are compared exactly; no version
stripping, case folding or demangling is performed.

## string-candidate

The module contains a printable string exactly equal to the candidate symbol.
This is a candidate for runtime lookup, not proof that the string is passed
to a lookup API. It may be unused data.

## embedded-string-candidate

The candidate's exact bytes occur inside a longer printable string, for
example `Unresolved symbol: fbGetGCPrivateKey`. The complete containing
string and zero-based `literal_byte_offset` are reported. This offset is
relative to the beginning of that printable string, not to the ELF file. This catches cases missed by
exact full-string matching, but increases false-positive potential because
diagnostic text and unrelated data may contain the same token.

## False negatives

Names constructed at runtime, split across literals, encrypted, compressed
or otherwise absent from scanned string data can evade detection. Static
linking and non-ELF mechanisms are outside the current model.

## Decision rule

Any hit is a preserve-pending-review indicator; string hits are not confirmed
lookups. A no-hit result is not proof of safety. It is reported as
`NO_REFERENCE_DETECTED` only when the selected module is byte-verified and
the manifest has known complete package coverage and all required evidence
fields. Otherwise the result is `INDETERMINATE`.
