# Measurements

Results from the real Macs. Empty parts are not measured yet.

## The Macs

| | Sending Mac | iMac |
|---|---|---|
| Model | MacBook Pro, M1 Pro (MacBookPro18,3) | iMac 5K 2019, Intel (iMac19,1) |
| macOS | 27.0.1 (26A434) | Sequoia 15.8.3 (24H241) |
| Address | | `tuan@192.168.1.117` |
| Cable interface | `bridge0`, MTU 1500 | `bridge0`, MTU 1500 |
| Address on `bridge0` | not noted yet | not noted yet |
| Xcode | not noted yet | |

Apple Team ID: `TF8DLLXVAJ`. Remove it and the address before the repository becomes public.

Thunderbolt cable: Belkin F2CD084.

## Tests before building, December 28, 2026

- **iMac automatic brightness** (`scripts/imac-auto-brightness-test.sh`): PASS. The brightness stayed the same with the sensor covered.
- **Display sizes** (`scripts/display-sizes-test.sh`, on the MacBook): PASS, by Tuan's decision. 2560 x 1440 and 2048 x 1152 are offered. The screenshot of System Settings shows a row of four sizes for the screen named iMac, with 2560 x 1440 third and More Space last. The script's own output was not saved.

## Gate 1: cable speed

Not measured yet.
