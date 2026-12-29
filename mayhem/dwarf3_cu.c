// First compilation unit of every Go fuzz binary, built with -g -gdwarf-3 (SPEC §6.2 item 10).
// The Go linker emits DWARF 4/5 for the Go code, which it cannot lower; the binary's debug-info
// version check reads the first CU, so this C unit comes first on the link line.
void mayhem_dwarf3_anchor(void) {}
