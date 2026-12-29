Blocker: GitHub repo creation, name, visibility and license require Owner
approval before this tooling can be published as a standalone repo.

Decisions pending (Owner):
  * Repo name (open)
  * Visibility (public/private/internal)
  * License (tooling = AGPL-3.0-or-later per XLibre licensing policy)
  * GitHub repository creation
  * Default branch (master/main)

Until approved, the tooling is developed locally under
_WORK_/nvidia-abi-tooling/ and must NOT be pushed to GitHub or redistributed.
No NVIDIA binaries are committed or redistributed — only text-only reference
data derived from locally extracted modules.

Shared-worktree writer ownership: none. Single local repo at
_WORK_/nvidia-abi-tooling/, branch `master`, HEAD b2240a2 (to be updated).
No shared worktree exists.

Related: existing in-tree tooling at scripts/nvidia-abi-check,
scripts/nvidia-undefined-symbols, scripts/fetch-nvidia-drivers,
scripts/list-nvidia-versions, scripts/fetch-all-nvidia-drivers and
.claude/skills/nvidia-abi/SKILL.md.

Inventory (observed via .run extraction):
  340.108=2, 390.157=8, 470.256.02=7, 550.142=8, 570.133.07=10
Wormhole corpus (Git blobs): 340.108=4, 390.157=8, 470.256.02=7,
550.142=8, 570.133.07=10
