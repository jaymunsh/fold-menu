# Helper-owned status item repair — 2026-11-01

Observed failure: six selected items were visible, no active recovery journal,
and the latest failure was `alreadyDisabled`. Docker Desktop's visible owner was
`com.electron.dockerdesktop`, but its Control Center row was owned by
`com.docker.docker`, with an explicit `menuItemLocations` reference to that helper.
The other five selected settings were allowed. Missing Docker lookup was treated
as false, aborting the entire hide operation on every restart.

The codec now resolves a single explicit helper association to the owning row,
without inventing a preference row or guessing from names. Conflicting aliases,
duplicate ownership, and helpers sharing one switch are rejected. Missing targets
are reported separately from genuinely disabled targets. Journal ownership,
post-write checks, and restoration remain intact.

Verification:
- Regression failed before the fix on helper lookup.
- All 19 test groups passed, including alias hide/restore, conflicting requests,
  ambiguous shared switch rejection, and missing-target errors.
- Release build and strict signature verification passed; existing legacy
  CGWindowListCreateImage deprecation warning remains.
- Real launch hid all six selected items on both displays, retaining PortManager.
- Docker Desktop popup 12980 and Tailscale popup 12982 opened, dismissed and re-hid.
- Normal quit restored all six original settings, including Docker's parent row,
  and removed the recovery journal.

The earlier report that two items initially did not hide cannot be reconstructed
from the one saved error record. This repair addresses the observed complete
failure and verifies both newly selected applications; it does not assert every
historical symptom had this same cause.
