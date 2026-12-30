/// A debug build stands next to the release. It has a red icon and "(DEBUG)" in the title, and doesn't turn on "Open at login"
/// by itself, because both would start then.
#if DEBUG
let isDebugBuild = true
#else
let isDebugBuild = false
#endif
