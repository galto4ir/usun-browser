# Benchmarks

`scripts/bench.sh` measures Usun Browser on this Mac with throwaway data folders:

```bash
make release && CONFIG=Release scripts/bench.sh
```

| Date | Build | Launch (first page) | 20 tabs | Memory (20 tabs) | Notes |
|---|---|---|---|---|---|
| 2026-11-27 | Release | 216 ms (678 ms process start to quit) | 609 ms | 2935 MB | M3 Pro, median of 5 launches |
| 2026-11-27 | Debug | 217 ms (759 ms process start to quit) | 608 ms | 2931 MB | M3 Pro, median of 5 launches |

Memory is the sum of each process's resident memory (pages shared between processes are
counted more than once), so it overstates real use. Compare only like with like.

Release mostly speeds up the Swift UI; Chromium is the same optimized binary in both
builds, which is why the two rows are so close.

## Speedometer 3 (by hand)

Speedometer measures how fast web apps respond; higher is better. On the same Mac, on
power, with other apps closed, open https://browserbench.org/Speedometer3.1/ in each
browser and run it three times; record the median.

| Date | Usun Browser (Release) | Chrome | Arc | Safari |
|---|---|---|---|---|
| (fill in) | | | | |

Usun Browser, Chrome and Arc share Chromium, so their scores should be close; Safari uses
WebKit. Ad and tracker blocking doesn't change Speedometer (it has no ads) but makes real
sites load less. The bundled list (EasyList and EasyPrivacy host rules with their
request-type and third-party limits and host exceptions, plus `extra-hosts.txt`) is parsed
off the main thread at launch (about 100 ms in Debug), so it doesn't hold up the window or
the first page.
