# Tetsu FAQ

Answers to common problems. If yours is not here, open an issue with the log
([How do I get the log?](#how-do-i-get-the-log)).

- [The stream freezes or the picture breaks for a moment on Wi-Fi](#the-stream-freezes-or-the-picture-breaks-for-a-moment-on-wi-fi)
- [The sound skips while I am in a Discord or FaceTime call](#the-sound-skips-while-i-am-in-a-discord-or-facetime-call)
- [Tetsu does not find my PS5](#tetsu-does-not-find-my-ps5)
- [Tetsu says "The PS5 did not start Remote Play"](#tetsu-says-the-ps5-did-not-start-remote-play)
- [The connection stopped and does not come back](#the-connection-stopped-and-does-not-come-back)
- [AltStore or SideStore cannot sign in with my Apple ID](#altstore-or-sidestore-cannot-sign-in-with-my-apple-id)
- [The iPad app stopped opening](#the-ipad-app-stopped-opening)
- [How do I get the log?](#how-do-i-get-the-log)

---

## The stream freezes or the picture breaks for a moment on Wi-Fi

The usual cause is **AirDrop**. When a nearby iPhone or iPad uses AirDrop, Handoff or a similar
feature, the Mac's Wi-Fi leaves your network's channel for a short time. The stream loses
packets, and the picture freezes or breaks.

Do one of these:

- **Use a cable** for the Mac or the PS5. A cable for both is best.
- **Set your router's 5 GHz Wi-Fi to channel 149** (80 MHz). AirDrop also uses channel 149, so
  the Wi-Fi does not need to leave your channel. Your router's settings page has this option.
- **Turn off AirDrop's Wi-Fi link while you play:**
  ```sh
  sudo ifconfig awdl0 down   # AirDrop, Sidecar and Universal Control stop working
  sudo ifconfig awdl0 up     # turn them on again (a restart also does this)
  ```

Tetsu 1.0.1 will handle short Wi-Fi gaps better.

## The sound skips while I am in a Discord or FaceTime call

When a call uses the **microphone of your AirPods** (or other Bluetooth headphones), macOS
puts them in call mode. In call mode the sound quality drops, and Bluetooth takes radio time
from the Wi-Fi. Tetsu's sound then skips.

Do one of these:

- In the call app, set the **input device** (microphone) to the Mac's built-in microphone. Keep
  the output on your headphones. The headphones then stay in normal mode.
- In Tetsu, open **Settings > Audio** and set **Audio Buffer Size** higher (for example 80 ms).
  The sound skips less, but it can be a little behind the picture.

## Tetsu does not find my PS5

- Make sure that the Mac or iPad and the PS5 are on the **same network**. Some routers have a
  separate guest network, or a separate network for each band.
- Allow **Local Network** access: **System Settings > Privacy & Security > Local Network >
  Tetsu** (on the iPad: **Settings > Privacy & Security > Local Network**).
- Turn on **Discovery** at the bottom of the console list.
- If it is still not found, add the console by its IP address with **+**. The PS5 shows its
  address in **Settings > Network > Connection Status**.

## Tetsu says "The PS5 did not start Remote Play"

The PS5 shows its user screen and no user is signed in. Select your user on the PS5, then
connect again. To stop this, turn on automatic sign-in for your user on the PS5.

## The connection stopped and does not come back

Check that your Mac or iPad is still on the same network as the PS5. A Mac can join another
known network by itself, for example after the router restarts. Select the right network in the
Wi-Fi menu, then connect again. To stop it, turn off **Auto-Join** for the other network in
**System Settings > Wi-Fi**.

## AltStore or SideStore cannot sign in with my Apple ID

AltStore and SideStore sign in to Apple from outside Apple's apps. Apple sometimes blocks this.
It is not a problem of Tetsu.

- **"This Apple Account has been locked"**: go to <https://iforgot.apple.com> and unlock it.
  Your data is safe.
- **"HTTP 503"** or another server error: Apple limits the number of sign-ins. Wait a few hours,
  then try one time. Each new try can make the wait longer.
- **Use a separate free Apple ID** for AltStore or SideStore, not your main one. Turn on
  two-factor authentication for it. A new account can be locked more easily, so wait a day
  before you use it.

## The iPad app stopped opening

With a free Apple ID, an app installed with AltStore or SideStore works for 7 days. Refresh it
in AltStore or SideStore before then.

## How do I get the log?

On the Mac, run this in Terminal after the problem. It copies the last 30 minutes of Tetsu's
log into a file on your desktop:

```sh
/usr/bin/log show --last 30m --predicate 'subsystem == "com.yangchetseng.tetsu"' > ~/Desktop/tetsu-log.txt
```

Attach `tetsu-log.txt` to your issue. Remove anything private first, such as IP addresses.
