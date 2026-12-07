---
title: "monitor-bar: fitur matikan monitor (disconnect)"
author: Ari
date: 2026-12-07
branch: main
---

## Decided
- Belum ada keputusan final; usulan: disconnect via private API CGSConfigureDisplayEnabled (seperti BetterDisplay), spike dulu sebelum fitur.
- Pengaman: jangan izinkan disconnect display aktif terakhir; display yang off tetap tampil di panel dengan tombol nyalakan.

## Tried and ruled out
- m1ddc `standby` (VCP 0xD6) cuma matikan panel; macOS tetap detect display di Settings, jadi tidak memenuhi "hilang dari Settings".

## Watch out
- Setelah disconnect, jalur DDC ke display itu hilang: kirim DDC (standby) sebelum disconnect, dan index display m1ddc bisa bergeser.
- Private API bisa rusak di update macOS; belum diverifikasi di Darwin 27.
