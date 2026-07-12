/* Bake detect_leaks=0 into the elf2nro target. elf2nro is a run-once batch CLI: ReadEntireFile
 * and friends allocate process-lifetime buffers that are never freed before exit (by design), so
 * LSan would report a "leak" on virtually every input. Mayhem owns ASAN_OPTIONS, so the leak
 * off-switch is compiled in here (weak default the runtime picks up) rather than set in the
 * Mayhemfile. All other ASan/UBSan memory-error and UB detection stays fully enabled and halting. */
const char *__asan_default_options(void) {
    return "detect_leaks=0";
}
