# Third-Party Notices

NTFSBuddy bundles the following third-party components inside `NTFSBuddy.app/Contents/Resources/runtime` for personal and non-commercial sharing with friends:

1. **NTFS-3G (`macos-fuse-t/ntfs-3g`, based on Tuxera ntfs-3g 2022.10.3)**
   - License: GNU General Public License v2.0 (GPL-2.0-or-later)
   - Source: https://github.com/macos-fuse-t/ntfs-3g
   - Used as standalone helper binaries (`ntfs-3g`, `ntfs-3g.probe`, `ntfsinfo`, `ntfslabel`, `ntfsfix`) invoked out-of-process.

2. **FUSE-T 1.2.9 (`libfuse-t.dylib` and `go-nfsv4`)**
   - Source / Releases: https://github.com/macos-fuse-t/fuse-t
   - License: `libfuse-t` is LGPL; the `go-nfsv4` backend binary is free for **non-commercial use only** per the FUSE-T license included in the upstream installer.
   - Do **not** redistribute NTFSBuddy commercially without obtaining an appropriate FUSE-T commercial license and complying with GPLv2 terms for `ntfs-3g`.
