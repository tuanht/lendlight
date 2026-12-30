# Keep the iMac unlocked while a Mac is connected

Approved by Tuan on December 30, 2026.

## Why

On December 30, the MacBook was locked at 10:15. At 10:25 its screen went to sleep, Lendlight sent the iMac's screen to sleep as well, and macOS locked the iMac. Tuan had to unlock both. While the iMac shows its own desktop, nothing kept it awake at all.

## What it does

A switch in Lendlight Display's window, **Keep this iMac unlocked while a Mac is connected**. It is off by default. While it is on:

| The Mac | The iMac |
|---|---|
| Connected and awake, or locked | Stays awake, with the Mac's picture or its own desktop |
| Its screen sleeps | Stays on and unlocked. The picture turns black, and the brightness goes as low as macOS allows |
| Its screen wakes | The brightness and the picture come back |
| Disconnects, or goes to sleep fully | If the screen was dark, it goes to sleep, and macOS locks it as usual |

- **Somebody uses the iMac meanwhile:** its brightness comes back within about a second. It goes dark again after 60 seconds without a key, click or movement.
- **Brightness:** the level and the automatic setting are saved on disk first, and come back also after a crash or a pulled cable. This is the only level that the app chooses itself.
- **Not possible:** unlocking an iMac that is locked. That needs the password, and Lendlight doesn't store it.

## Price

Anyone at the iMac can use it while the Mac is locked. The switch says so.

## Approaches

- **Stay on, black and dark** (chosen): no password, and only while a Mac is connected.
- **Picture above the lock screen:** the iMac would stay locked, but it needs private functions that may not work.
- **Turn off the password in macOS:** no code, but the iMac would never lock by itself.
