// SPDX-FileCopyrightText: 2026 Wisbendji Fimerlus <archledger236@gmail.com>
// SPDX-License-Identifier: GPL-2.0-or-later
#pragma once

#include <QByteArray>
#include <QImage>

#include <algorithm>
#include <array>
#include <cstdint>
#include <utility>
#include <vector>

namespace copytexttest
{
inline uint8_t gfMul(uint8_t a, uint8_t b)
{
    uint8_t res = 0;
    for (int i = 0; i < 8; ++i) {
        if (b & 1U) {
            res ^= a;
        }
        const bool carry = (a & 0x80U) != 0;
        a <<= 1U;
        if (carry) {
            a ^= 0x1dU; // x^8 + x^4 + x^3 + x^2 + 1 (0x11d)
        }
        b >>= 1U;
    }
    return res;
}

// Deterministic ISO/IEC 18004 Version 1-L (21x21, byte mode, up to 17 bytes) QR image generator
// for offline tests without binary fixtures.
inline QImage makeVersion1QrImage(const QByteArray &payload, int modulePx = 6, int quietModules = 4)
{
    Q_ASSERT(payload.size() <= 17);
    // 1. Build 19 data codewords (mode 0100, 8-bit count, bytes, terminator, pad 0xEC/0x11).
    std::vector<bool> bits;
    auto pushBits = [&bits](uint32_t value, int count) {
        for (int i = count - 1; i >= 0; --i) {
            bits.push_back(((value >> i) & 1U) != 0);
        }
    };
    pushBits(0b0100U, 4);
    pushBits(static_cast<uint32_t>(payload.size()), 8);
    for (char ch : payload) {
        pushBits(static_cast<uint8_t>(ch), 8);
    }
    constexpr int maxDataBits = 19 * 8;
    const int termBits = std::min(4, maxDataBits - static_cast<int>(bits.size()));
    pushBits(0, termBits);
    while (bits.size() % 8 != 0) {
        bits.push_back(false);
    }
    std::vector<uint8_t> codewords;
    codewords.reserve(26);
    for (size_t i = 0; i < bits.size(); i += 8) {
        uint8_t byte = 0;
        for (int b = 0; b < 8; ++b) {
            byte = static_cast<uint8_t>((byte << 1U) | (bits[i + b] ? 1U : 0U));
        }
        codewords.push_back(byte);
    }
    const std::array<uint8_t, 2> pads{0xecU, 0x11U};
    for (size_t idx = 0; codewords.size() < 19; ++idx) {
        codewords.push_back(pads[idx % 2]);
    }

    // 2. Compute 7 Reed-Solomon EC codewords over GF(256).
    std::array<uint8_t, 8> gen{1, 0, 0, 0, 0, 0, 0, 0};
    uint8_t alphaPow = 1;
    for (int i = 0; i < 7; ++i) {
        for (int j = i + 1; j >= 1; --j) {
            gen[j] = static_cast<uint8_t>(gen[j] ^ gfMul(gen[j - 1], alphaPow));
        }
        alphaPow = gfMul(alphaPow, 2);
    }
    std::array<uint8_t, 7> rem{};
    for (uint8_t cw : codewords) {
        const uint8_t factor = static_cast<uint8_t>(cw ^ rem[0]);
        for (int j = 0; j < 6; ++j) {
            rem[j] = static_cast<uint8_t>(rem[j + 1] ^ gfMul(gen[j + 1], factor));
        }
        rem[6] = gfMul(gen[7], factor);
    }
    for (uint8_t ec : rem) {
        codewords.push_back(ec);
    }

    // 3. Lay out 21x21 module matrix (function patterns + data + mask 0 + format bits).
    constexpr int kSize = 21;
    std::array<std::array<bool, kSize>, kSize> dark{};
    std::array<std::array<bool, kSize>, kSize> reserved{};

    auto setFunction = [&](int r, int c, bool isDark) {
        if (r >= 0 && r < kSize && c >= 0 && c < kSize) {
            dark[r][c] = isDark;
            reserved[r][c] = true;
        }
    };
    auto drawFinder = [&](int top, int left) {
        for (int r = -1; r <= 7; ++r) {
            for (int c = -1; c <= 7; ++c) {
                const bool inBorder = (r >= 0 && r <= 6 && c >= 0 && c <= 6);
                const bool isDark = inBorder && (r == 0 || r == 6 || c == 0 || c == 6 || (r >= 2 && r <= 4 && c >= 2 && c <= 4));
                setFunction(top + r, left + c, isDark);
            }
        }
    };
    drawFinder(0, 0);
    drawFinder(0, 14);
    drawFinder(14, 0);

    for (int i = 8; i <= 12; ++i) {
        setFunction(6, i, (i % 2) == 0);
        setFunction(i, 6, (i % 2) == 0);
    }
    setFunction(13, 8, true); // always-dark module

    // Reserve format information cells.
    for (int i = 0; i <= 8; ++i) {
        if (i != 6) {
            reserved[8][i] = true;
            reserved[i][8] = true;
        }
    }
    for (int i = 13; i < kSize; ++i) {
        reserved[8][i] = true;
    }
    for (int i = 14; i < kSize; ++i) {
        reserved[i][8] = true;
    }

    // Place 26*8 = 208 bits zig-zag upward/downward with mask 0: (r + c) % 2 == 0.
    int bitIndex = 0;
    bool upward = true;
    for (int right = kSize - 1; right >= 1; right -= 2) {
        if (right == 6) {
            right = 5;
        }
        for (int step = 0; step < kSize; ++step) {
            const int r = upward ? (kSize - 1 - step) : step;
            for (int dx = 0; dx < 2; ++dx) {
                const int c = right - dx;
                if (reserved[r][c]) {
                    continue;
                }
                bool bit = false;
                if (bitIndex < static_cast<int>(codewords.size()) * 8) {
                    const uint8_t cw = codewords[bitIndex / 8];
                    bit = ((cw >> (7 - (bitIndex % 8))) & 1U) != 0;
                    ++bitIndex;
                }
                if (((r + c) % 2) == 0) {
                    bit = !bit;
                }
                dark[r][c] = bit;
            }
        }
        upward = !upward;
    }

    // Write format info for ECC Level L (01) + Mask 0 (000) -> 0x77c4.
    constexpr uint16_t kFormatBits = 0x77c4U;
    auto fmtBit = [](int idx) {
        return ((kFormatBits >> idx) & 1U) != 0;
    };
    const std::array<std::pair<int, int>, 15> copy1{{
        {0, 8},
        {1, 8},
        {2, 8},
        {3, 8},
        {4, 8},
        {5, 8},
        {7, 8},
        {8, 8},
        {8, 7},
        {8, 5},
        {8, 4},
        {8, 3},
        {8, 2},
        {8, 1},
        {8, 0},
    }};
    const std::array<std::pair<int, int>, 15> copy2{{
        {8, 20},
        {8, 19},
        {8, 18},
        {8, 17},
        {8, 16},
        {8, 15},
        {8, 14},
        {8, 13},
        {14, 8},
        {15, 8},
        {16, 8},
        {17, 8},
        {18, 8},
        {19, 8},
        {20, 8},
    }};
    for (int i = 0; i < 15; ++i) {
        dark[copy1[i].first][copy1[i].second] = fmtBit(i);
        dark[copy2[i].first][copy2[i].second] = fmtBit(i);
    }

    // 4. Render onto crisp white background with quiet zone.
    const int dim = (kSize + 2 * quietModules) * modulePx;
    QImage img(dim, dim, QImage::Format_RGB32);
    img.fill(Qt::white);
    for (int r = 0; r < kSize; ++r) {
        for (int c = 0; c < kSize; ++c) {
            if (!dark[r][c]) {
                continue;
            }
            const int x0 = (quietModules + c) * modulePx;
            const int y0 = (quietModules + r) * modulePx;
            for (int dy = 0; dy < modulePx; ++dy) {
                auto *row = reinterpret_cast<QRgb *>(img.scanLine(y0 + dy));
                for (int dx = 0; dx < modulePx; ++dx) {
                    row[x0 + dx] = qRgb(0, 0, 0);
                }
            }
        }
    }
    return img;
}
}
