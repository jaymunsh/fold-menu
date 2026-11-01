# Reduce native hiding overhead

Scope authorized by user after the specific optimization proposal: retain hiding,
verification and crash recovery; remove idle legacy anchor polling on macOS 27,
and duplicate settings operations. No change to the five-second recovery check.

1. Add regression assertions for fresh-read/no-op writes, changed-state readback,
   journal preservation, and forced reapplication when AX disagrees with preferences.
2. Read only once before an existing-session mutation. Skip equal writes except
   explicit recovery. Keep a fresh post-write read and the first-hide journal ordering.
3. Start the 250 ms anchor timer only for legacy overlays or an open/pending settings
   window. Restart on opening settings, stop on closing, preserve macOS 26 behavior.
4. Run the suite and signed build; test settings reopen/close, all four menus and
   unrelated icon changes. Report deterministic operation counts, not assumed CPU gains.
