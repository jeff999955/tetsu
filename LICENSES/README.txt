Licences of Tetsu and of the code inside Tetsu.app

Tetsu (lib/, macos/, ipados/) is free software under the GNU Affero General
Public License version 3 only, with the OpenSSL exception: COPYING and
AGPL-3.0-only-OpenSSL.txt. Source: https://github.com/jeff999955/tetsu

The Mac app links these libraries statically (scripts/release-macos.sh), or holds
code taken from them. Each one keeps its own licence:

  File                              Library and where it comes from
  OpenSSL-Apache-2.0.txt            OpenSSL 3 libcrypto (Homebrew openssl@3, static)
  opus-BSD-3-Clause.txt             Opus (cmake/Dependencies.cmake)
  speexdsp-BSD-3-Clause.txt         SpeexDSP (cmake/Dependencies.cmake)
  nanopb-Zlib.txt                   nanopb (third-party/nanopb)
  jerasure-BSD-3-Clause.txt         Jerasure (third-party/jerasure)
  gf-complete-BSD-3-Clause.txt      GF-Complete (third-party/gf-complete)
  vl_rbsp-MIT.txt                   lib/src/vl_rbsp.h, from Mesa (AMD)
  libplacebo-LGPL-2.1-or-later.txt  libplacebo: the deband, colour and statistics rules of
                                    the Metal renderer (macos/RenderMetal/shaders/chiaki_metal.metal,
                                    macos/RenderMetal/src/post.c, geometry.c, stats.c)
  SDL-Zlib.txt                      SDL: the DualSense report framing, ported to Swift
                                    (macos/Sources/Platform/macOS/Input/DualSenseHID.swift)
