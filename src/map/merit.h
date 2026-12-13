/*
===========================================================================

  Copyright //(c) 2010-2012 Darkstar Dev Teams

  This program is free software: you can redistribute it and/or modify
  it under the terms of the GNU General Public License as published by
  the Free Software Foundation, either version 3 of the License, or
  //(at your option) any later version.

  This program is distributed in the hope that it will be useful,
  but WITHOUT ANY WARRANTY; without even the implied warranty of
  MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
  GNU General Public License for more details.

  You should have received a copy of the GNU General Public License
  along with this program.  If not, see http://www.gnu.org/licenses/

===========================================================================
*/

#pragma once

#include "common/cbasetypes.h"
#include "data/enums/merit.h"
#include "data/enums/merit_category.h"
#include "data/enums/skill_type.h"

#include <optional>
#include <unordered_map>

constexpr uint16 kMeritPacketSlots = 305; // 5 full packages of 61 elements

struct Merit_t
{
    union
    {
        struct
        {
            uint16 id;    // merit id
            uint8  next;  // required merit points for next upgrade
            uint8  count; // number of upgrades
        };

        uint32 data; // data sent in packet
    };

    uint32            value;      // the coefficient of variation of the parameter that is bound to merit
    uint8             upgrade;    // maximum number of upgrades, and the length of costs
    uint32            jobs;       // bitmask of jobs for which merit has effect
    xi::MeritCategory category;   // category which merit belongs to
    uint16            spellid;    // associated spell ID to learn/unlearn
    uint16            wsunlockid; // associated Weaponskill Unlock ID to learn/unlearn
    const uint8*      costs;      // merit points required for each successive upgrade, owned by the dataset
};

class CCharEntity;
class CBattleEntity;

class CMeritPoints
{
public:
    CMeritPoints(CCharEntity* PChar);

    auto GetLimitPoints() const -> uint16;
    auto GetMeritPoints() const -> uint8;
    auto GetMeritValue(xi::Merit merit, const CCharEntity* PChar) -> int32;
    // XI: Forever Offline (2026-11-30, squad ability checks and merits): these upgrades (the owner's) for another holder: the
    // job and level rules read the holder's main job and level. A squad mate uses its owner's merits this way.
    auto GetMeritValueFor(xi::Merit merit, const CBattleEntity* PHolder) -> int32;
    auto GetMeritCountInSameCategory(xi::Merit merit) const -> uint16;

    // XI: Forever Offline (2026-12-11, Squadmates V2 step 5b, design 3.4 "yours replace its own"): the merits that COUNT
    // for this character. Its own, or, for a squad mate's body while the perk "Merits" is on (meritoverlay::Set, from
    // modules/custom/cpp/v2_body.cpp), its owner's while both are in one area. GetMeritValue and the four places that read
    // an upgrade count for an effect (Ambush, merit traits, merit abilities) ask these. Its own merits are never
    // changed: raising, lowering, saving, the merit menu and !recruit merit see and change its own as before.
    auto Counting() -> CMeritPoints*;
    auto GetMeritCountCounting(xi::Merit merit) -> uint8;

    auto AddLimitPoints(uint16 points) -> bool;
    auto IsMeritExist(xi::Merit merit) const -> bool;

    void RaiseMerit(xi::Merit merit);
    void LowerMerit(xi::Merit merit);

    void SetLimitPoints(uint16 points); // used for loading player limit points on login
    void SetMeritPoints(uint16 points); // used for loading player merit points on login

    auto GetMerit(xi::Merit merit) -> const Merit_t*;
    auto GetMeritByIndex(uint16 index) const -> const Merit_t*;

    void LoadMeritPoints(uint32 charid);
    void SaveMeritPoints(uint32 charid);

private:
    uint16       m_LimitPoints{};
    uint8        m_MeritPoints{};
    CCharEntity* m_PChar;

    // (XI: Forever Offline, 2026-12-06) upgrades the database holds above a merit's maximum on this world (bought with
    // Expanded merit caps on, now off, or by a hardcore character's old regular self): kept as they are, never cut
    std::unordered_map<uint16, uint8> m_held;
    Merit_t      merits[kMeritPacketSlots]{};

    auto GetMeritPointer(xi::Merit merit) -> Merit_t*;
};

// XI: Forever Offline (2026-12-11, Squadmates V2 step 5b): whose merits count for a squad mate's body (in memory only;
// cleared when the perk goes off, the body is dismissed, released or logs out, and empty after a restart)
namespace meritoverlay
{

void Set(uint32 bodyId, uint32 ownerId); // ownerId 0: its own again
auto OwnerOf(uint32 bodyId) -> uint32;   // 0: its own

}; // namespace meritoverlay

namespace meritNameSpace
{

void LoadMeritsList(); // load the global list of merits

auto GetSkillMerit(xi::SkillType skill) -> std::optional<xi::Merit>;

}; // namespace meritNameSpace
