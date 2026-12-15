// XI: Forever Offline (2026-12-12, Sethy: Ridill 1 in 6 at "Monster item drops" 100x; Hurami: "yes, let's accommodate this")
//
// A drop group is a slot that gives one of several items, picked by weight: Fafnir's Andvaranauts 95 / Ridill 5.
// map.DROP_RATE_MULTIPLIER only raised the chance that the slot gives anything, so in a slot that always gives
// something it could never help the rare item. Now it also reaches inside the slot: every item except the most
// common one (or ones, when several share the highest weight) has its weight times the multiplier.
//   Fafnir at 1x: 95 / 5 (5%). At 2x: 95 / 10 (9.5%). At 10x: 95 / 50 (34%). At 100x: 95 / 500 (84%).
// At 1 nothing changes, and the caller keeps the game's own integer pick there. A slot whose items all weigh the same
// has no rare item and is left as it is. Below 1 the rare items get rarer, as the whole setting does.
// (2026-12-13, SprinklesAK) A "nothing" share (one_of member `nothing`, item 0) is not an item: it keeps its weight, so a
// higher setting never makes the slot give nothing more often. Sewer Syrup's Jelly Ring (95 / nothing 5) fell to 65% at 10x.
#pragma once

#include <cstddef>
#include <cstdint>
#include <vector>

namespace dropshare
{
    // The index of the item that `roll01` (0 <= roll01 < 1) picks, or -1 when there is nothing to pick.
    // `nothing[i]` marks a "nothing" share, which keeps its weight (shorter than `weights`: the rest are items).
    inline auto pick(const std::vector<std::uint16_t>& weights, const double rate, const double roll01, const std::vector<bool>& nothing = {}) -> int
    {
        std::uint16_t most = 0;
        for (const auto weight : weights)
        {
            if (weight > most)
            {
                most = weight;
            }
        }

        if (most == 0)
        {
            return -1;
        }

        const double factor = rate > 0.0 ? rate : 1.0;

        std::vector<double> shares(weights.size(), 0.0);
        double              total = 0.0;
        for (std::size_t i = 0; i < weights.size(); ++i)
        {
            shares[i] = static_cast<double>(weights[i]);
            if (weights[i] != most && !(i < nothing.size() && nothing[i]))
            {
                shares[i] *= factor;
            }

            total += shares[i];
        }

        const double target = (roll01 < 0.0 ? 0.0 : roll01) * total;
        double       upTo   = 0.0;
        int          last   = -1;
        for (std::size_t i = 0; i < shares.size(); ++i)
        {
            if (shares[i] <= 0.0)
            {
                continue;
            }

            last = static_cast<int>(i);
            upTo += shares[i];
            if (target < upTo)
            {
                return last;
            }
        }

        return last; // (a roll at the very top after rounding: the last item that can drop)
    }
} // namespace dropshare
