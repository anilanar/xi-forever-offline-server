// g++ -std=c++20 -I src/map tools/tests/test_dropshare.cpp -o /tmp/test_dropshare && /tmp/test_dropshare
// "Monster item drops" inside a drop group (src/map/utils/dropshare.h).
#include "utils/dropshare.h"

#include <cmath>
#include <cstdio>

static int passed = 0, failed = 0;
static void check(bool ok, const char* what)
{
    if (ok) { ++passed; } else { ++failed; std::printf("FAIL: %s\n", what); }
}

// the share of item `index` over an even sweep of rolls
static double share(const std::vector<std::uint16_t>& w, double rate, int index)
{
    const int steps = 200000;
    int       hits  = 0;
    for (int i = 0; i < steps; ++i)
    {
        if (dropshare::pick(w, rate, (i + 0.5) / steps) == index) { ++hits; }
    }
    return static_cast<double>(hits) / steps;
}

static bool near(double a, double b) { return std::fabs(a - b) < 0.002; }

int main()
{
    const std::vector<std::uint16_t> fafnir = { 95, 5 };
    check(near(share(fafnir, 1.0, 1), 0.05), "1x: Ridill 5%");
    check(near(share(fafnir, 2.0, 1), 10.0 / 105.0), "2x: Ridill 9.5%");
    check(near(share(fafnir, 10.0, 1), 50.0 / 145.0), "10x: Ridill 34%");
    check(near(share(fafnir, 100.0, 1), 500.0 / 595.0), "100x: Ridill 84%");
    check(near(share(fafnir, 0.5, 1), 2.5 / 97.5), "0.5x: Ridill rarer");
    check(share(fafnir, 100.0, 0) > 0.15, "the common item still drops at 100x");

    const std::vector<std::uint16_t> abj = { 31, 23, 23, 23 };
    check(near(share(abj, 2.0, 0), 31.0 / 169.0) && near(share(abj, 2.0, 2), 46.0 / 169.0), "four items: only the most common keeps its weight");

    const std::vector<std::uint16_t> even = { 500, 500 };
    check(near(share(even, 50.0, 0), 0.5) && near(share(even, 50.0, 1), 0.5), "items of the same weight: nothing changes");

    const std::vector<std::uint16_t> twoTop = { 40, 40, 20 };
    check(near(share(twoTop, 4.0, 2), 80.0 / 160.0) && near(share(twoTop, 4.0, 0), 0.25), "two most common items both keep their weight");

    check(dropshare::pick({}, 2.0, 0.3) == -1 && dropshare::pick({ 0, 0 }, 2.0, 0.3) == -1, "nothing to pick");
    check(dropshare::pick({ 0, 7 }, 3.0, 0.0) == 1 && dropshare::pick({ 7, 0 }, 3.0, 0.999999) == 0, "an item of weight 0 is never picked");
    check(dropshare::pick(fafnir, 100.0, 1.0) == 1 && dropshare::pick(fafnir, 100.0, -1.0) == 0, "rolls at the edges stay inside");
    check(near(share(fafnir, 0.0, 1), 0.05) && near(share(fafnir, -3.0, 1), 0.05), "a rate of 0 or less counts as 1");

    // (2026-12-13) a "nothing" share keeps its weight: a higher setting never makes the slot give nothing more often
    const std::vector<std::uint16_t> syrup = { 95, 5 }; // Sewer Syrup: Jelly Ring 95 / nothing 5
    const std::vector<bool>          syrupNothing = { false, true };
    auto shareWith = [](const std::vector<std::uint16_t>& w, const std::vector<bool>& n, double rate, int index)
    {
        const int steps = 200000;
        int       hits  = 0;
        for (int i = 0; i < steps; ++i)
        {
            if (dropshare::pick(w, rate, (i + 0.5) / steps, n) == index) { ++hits; }
        }
        return static_cast<double>(hits) / steps;
    };
    check(near(shareWith(syrup, syrupNothing, 10.0, 0), 0.95) && near(shareWith(syrup, syrupNothing, 100.0, 0), 0.95), "Jelly Ring stays 95% at 10x and 100x");
    check(near(share(syrup, 10.0, 0), 95.0 / 145.0), "without the mark the 5 is boosted, as before (95 / 50 at 10x)");

    const std::vector<std::uint16_t> mostlyNothing = { 20, 80 }; // a rare item, nothing the rest
    check(near(shareWith(mostlyNothing, { false, true }, 2.0, 0), 40.0 / 120.0), "a nothing share that is the most common: the item is boosted");

    const std::vector<std::uint16_t> threeWay = { 60, 30, 10 }; // two items and nothing
    check(near(shareWith(threeWay, { false, false, true }, 2.0, 1), 60.0 / 130.0) && near(shareWith(threeWay, { false, false, true }, 2.0, 2), 10.0 / 130.0),
          "with nothing beside two items: the rarer item is boosted, nothing keeps its 10");

    std::printf("%d passed, %d failed\n", passed, failed);
    return failed ? 1 : 0;
}
