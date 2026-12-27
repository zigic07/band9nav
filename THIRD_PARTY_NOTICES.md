# Third-Party Notices

This repository is derived from protocol behavior and independent public evidence listed in the approved design. Reference implementations are not linked into the runtime unless explicitly listed here.

Runtime and test dependencies, their pinned versions, roles, and required notices are added with the implementation that introduces them.

The protocol laboratory is a clean, narrow implementation based on behavior documented in the BlueBand POC. Its provenance and fixed reference revisions are recorded in the approved design and its `CAPTURE.md` file.

## swift-crypto 4.5.1

Apple's Apache-2.0-licensed Swift Crypto package supplies CryptoKit-compatible HMAC and SHA-256 behavior on Linux and re-exports CryptoKit on Apple platforms. Its license and notices are distributed by Swift Package Manager with the dependency source.

## CryptoSwift 1.10.0

CryptoSwift is used only by `BlueBandCryptoTests` as an independent Linux AES block provider. It is not linked into the iOS application. CryptoSwift requires retention of its license and the following acknowledgement: This product includes software developed by Marcin Krzyzanowski (https://krzyzanowskim.com/).

## Xiaomi Vela toolkit

`aiot-toolkit` 2.0.5 and `@aiot-toolkit/jsc` 1.0.3 are development-only tools used to compile and verify the Band 10 RPK. Their transitive dependency tree is locked in `apps/band/package-lock.json`; it is not linked into the iOS application.

## XcodeGen 2.46.0 and Gitleaks 8.30.0

CI downloads checksum-pinned release binaries for project generation and secret scanning. Neither binary is distributed inside BlueBandMap runtime artifacts.

## VietMap maps-sdk-ios and MapLibre Native 5.13.0

The iOS application links Vietmap's library `VietMap.xcframework` from https://github.com/vietmap-company/maps-sdk-ios at the revision in `tools/ios/fetch-vietmap.sh`. It draws the pictures for the Band and the large map on the iPhone. Vietmap publishes it under the MIT License:

Copyright (c) 2023 Vietmap

Permission is hereby granted, free of charge, to any person obtaining a copy of this software and associated documentation files (the "Software"), to deal in the Software without restriction, including without limitation the rights to use, copy, modify, merge, publish, distribute, sublicense, and/or sell copies of the Software, and to permit persons to whom the Software is furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY, FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM, OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE SOFTWARE.

The library is a build of MapLibre Native for iOS (https://github.com/maplibre/maplibre-native), used under the BSD 2-Clause License:

Copyright (c) 2021 MapLibre contributors

Copyright (c) 2018-2021 MapTiler.com

Copyright (c) 2014-2020 Mapbox

Redistribution and use in source and binary forms, with or without modification, are permitted provided that the following conditions are met:

- Redistributions of source code must retain the above copyright notice, this list of conditions and the following disclaimer.
- Redistributions in binary form must reproduce the above copyright notice, this list of conditions and the following disclaimer in the documentation and/or other materials provided with the distribution.

THIS SOFTWARE IS PROVIDED BY THE COPYRIGHT HOLDERS AND CONTRIBUTORS "AS IS" AND ANY EXPRESS OR IMPLIED WARRANTIES, INCLUDING, BUT NOT LIMITED TO, THE IMPLIED WARRANTIES OF MERCHANTABILITY AND FITNESS FOR A PARTICULAR PURPOSE ARE DISCLAIMED. IN NO EVENT SHALL THE COPYRIGHT OWNER OR CONTRIBUTORS BE LIABLE FOR ANY DIRECT, INDIRECT, INCIDENTAL, SPECIAL, EXEMPLARY, OR CONSEQUENTIAL DAMAGES (INCLUDING, BUT NOT LIMITED TO, PROCUREMENT OF SUBSTITUTE GOODS OR SERVICES; LOSS OF USE, DATA, OR PROFITS; OR BUSINESS INTERRUPTION) HOWEVER CAUSED AND ON ANY THEORY OF LIABILITY, WHETHER IN CONTRACT, STRICT LIABILITY, OR TORT (INCLUDING NEGLIGENCE OR OTHERWISE) ARISING IN ANY WAY OUT OF THE USE OF THIS SOFTWARE, EVEN IF ADVISED OF THE POSSIBILITY OF SUCH DAMAGE.

The map shown with it is © Vietmap, with data © OpenStreetMap contributors under the Open Database License (https://www.openstreetmap.org/copyright).

## Freeband (Band 9 fork addition)

`apps/ios/Adapters/MiFitness/MiFitnessKeyReader.swift` adapts the Mi Fitness `VirtualDevice_registerList` reading approach from Freeband (https://github.com/cobanov/freeband), used under the MIT License:

Copyright (c) 2026 Mert Cobanov

Permission is hereby granted, free of charge, to any person obtaining a copy of this software and associated documentation files (the "Software"), to deal in the Software without restriction, including without limitation the rights to use, copy, modify, merge, publish, distribute, sublicense, and/or sell copies of the Software, and to permit persons to whom the Software is furnished to do so, subject to the following conditions: The above copyright notice and this permission notice shall be included in all copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY, FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM, OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE SOFTWARE.
