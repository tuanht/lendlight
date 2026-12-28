# Lendlight

Use an iMac 5K as a display for another Mac, over one Thunderbolt cable.

**Status:** design stage. There is no app code yet. Two small tests have run on real Macs, and their results are in [measurements](docs/measurements.md).

## What it aims to do

- Show the picture without video encoding, in full color when the screen is still
- Reach 5K at 60 frames per second, with reduced color during fast motion
- Let the brightness keys change whichever screen the pointer is on
- Offer a setting, off by default, that lets the iMac follow the MacBook's automatic brightness. The iMac's own is switched off meanwhile and put back afterwards
- Offer the iMac's five sizes, from Larger Text to More Space, in the other Mac's System Settings, for the iMac alone
- With the display disconnected and the cable in, let the other Mac's keyboard and trackpad control the iMac's own desktop, as smoothly as on that Mac
- Find the other Mac and connect by itself, over the cable only
- Show the lock screen

The first version is for an M1 MacBook Pro or M1 Mac mini sending to a 2019 Intel iMac 5K. A Linux sender is planned for later.

## Documents

- [Design](docs/superpowers/specs/2026-12-27-lendlight-design.md)
- [Build plan](docs/superpowers/plans/2026-12-27-lendlight-plan.md), with "How to start" near the end
- [App icon](design/icon/Lendlight-icon.svg)

## License

[GPL-3.0](LICENSE)
