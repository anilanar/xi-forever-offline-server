/*
===========================================================================

  Copyright (c) 2026 LandSandBoat Dev Teams

  This program is free software: you can redistribute it and/or modify
  it under the terms of the GNU General Public License as published by
  the Free Software Foundation, either version 3 of the License, or
  (at your option) any later version.

  This program is distributed in the hope that it will be useful,
  but WITHOUT ANY WARRANTY; without even the implied warranty of
  MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
  GNU General Public License for more details.

  You should have received a copy of the GNU General Public License
  along with this program.  If not, see http://www.gnu.org/licenses/

===========================================================================
*/

#include "gambits_stepin.h"

#include "ai/ai_container.h"
#include "common/earth_time.h"
#include "entities/battle_entity.h"
#include "spell.h"

namespace gambits::stepin
{

auto IsAreaSelfSpell(const CSpell* PSpell, const CBattleEntity* PTarget, const CBattleEntity* PCaster) -> bool
{
    if (PSpell == nullptr || PTarget != PCaster)
    {
        return false;
    }

    return PSpell->getAOE() == xi::SpellAoe::Radial && PSpell->getSpellGroup() != xi::SpellGroup::Song && PSpell->getRadius() >= 5.0f &&
           (PSpell->getValidTarget() & xi::TargetType::Enemy) == xi::TargetType::None;
}

auto WaitFor(const bool fighting) -> timer::duration
{
    if (fighting)
    {
        return 4s;
    }

    return 7s;
}

auto Covers(const CBattleEntity* PCaster, const CBattleEntity* PLeader, const float radius, const std::function<void(const std::function<void(const CBattleEntity*)>&)>& forMembers) -> bool
{
    if (distance(PCaster->loc.p, PLeader->loc.p) > radius - 1.5f)
    {
        return false;
    }

    if (PLeader->PAI->IsEngaged())
    {
        return true; // in a fight nobody is called off the monster for it
    }

    bool covered = true;
    // clang-format off
    forMembers([&](const CBattleEntity* PMember)
    {
        if (PMember == nullptr || PMember == PCaster || PMember == PLeader || PMember->isDead() || PMember->PAI->IsEngaged() ||
            PMember->GetLocalVar("SQUAD_PULL_PHASE") != 0 || PMember->getZone() != PLeader->getZone() ||
            distance(PMember->loc.p, PLeader->loc.p) > MemberNear)
        {
            return; // (out pulling, fighting, or left behind: not waited for)
        }

        if (distance(PCaster->loc.p, PMember->loc.p) > radius - 1.0f)
        {
            covered = false;
        }
    });
    // clang-format on
    return covered;
}

void Gather(CBattleEntity* PLeader, const int seconds)
{
    PLeader->SetLocalVar("SQUAD_GATHER", static_cast<uint32>(earth_time::timestamp() + seconds));
}

} // namespace gambits::stepin
