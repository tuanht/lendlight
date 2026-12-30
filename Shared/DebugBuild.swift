/// A debug build stands next to the release, so it doesn't turn on "Open at login" by itself. Both would start then.
#if DEBUG
let isDebugBuild = true
#else
let isDebugBuild = false
#endif
