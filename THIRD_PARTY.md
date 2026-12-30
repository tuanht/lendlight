# Third-party code

| File | Source | License | Changes |
|---|---|---|---|
| `Sender/VirtualDisplayAPI.h` | [OpenDisplay](https://github.com/peetzweg/opendisplay), `Mac/CGVirtualDisplayPrivate.h`, commit `02f97e36b86bb57b6781fb3590a0c6553e275a0f`. Copyright (c) 2026 Philip Poloczek. The interface was first published by Khaos Tian (VirtualDisplayExp) | GPL-3.0 | Renamed, added color primaries and white point, `initWithDescriptor:` may return nil |
| `Shared/GestureEvent.swift` | [GlassPad](https://github.com/ok123zxx/GlassPad), `Sources/TrackpadEngine.swift`, commit `49536238a2dcb0334d0dfc8c3a8bbfbad4d5136e`. Copyright (c) 2026 Tsang (ok123zxx) | MIT | Only the numbers of the event fields for a pinch and the way to look up private functions. Written anew |
| `Sparkle.framework` in both apps | [Sparkle](https://github.com/sparkle-project/Sparkle), version 2.11.2, as the project publishes it. Copyright (c) 2006-2013 Andy Matuschak and others | MIT, and other free licenses for its parts. The whole text is in `Sparkle-LICENSE.txt` in each zip | None. Signed again in the releases |
