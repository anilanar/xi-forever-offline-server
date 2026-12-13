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

#include "gambits_cast_policy.h"

#include "gambits_host.h"
#include "squad_spell_target.h"
#include "trust_cast_gate.h"

#include "ai/ai_container.h"
#include "ai/states/magic_state.h"
#include "entities/char_entity.h"
#include "entities/trust_entity.h"
#include "spell.h"
#include "status_effect_container.h"

namespace gambits::castpolicy
{

auto IsCompanionCaster(const CBattleEntity* PMember) -> bool
{
    if (PMember->objtype == TYPE_TRUST)
    {
        return true;
    }

    return PMember->objtype == TYPE_PC && ContainerOf(const_cast<CBattleEntity*>(PMember)) != nullptr;
}

// (moved here unchanged from CTrustController::Cast, 2026-12-05: POwner is any battle entity, PMaster and squadRules are given)
auto Aim(CBattleEntity* POwner, CCharEntity* PMaster, const EntityId& target, CSpell* PSpell, const bool squadRules) -> std::optional<EntityId>
{
    const auto spellid = PSpell->getID();

    const auto validTargets = PSpell->getValidTarget();
    const bool songOnSelf   = PSpell->getSpellGroup() == xi::SpellGroup::Song && (validTargets & xi::TargetType::Self) != xi::TargetType::None &&
                              (validTargets & xi::TargetType::Enemy) == xi::TargetType::None && PSpell->getAOE() != xi::SpellAoe::None &&
                              !POwner->StatusEffectContainer->HasStatusEffect(xi::StatusEffect::Pianissimo);
    auto       castTarget   = (validTargets == xi::TargetType::Self || songOnSelf) ? EntityId(POwner) : target;

    // XI: Forever Offline (2026-12-04, Discord Hyperion, squad_spell_target.h): a squad mate's enemy-only spell aimed at itself or
    // a party member ("Self: MP >= 50% -> Best nuke") goes to its own enemy; with none it is not cast. Before, it hit the mate.
    if (squadRules)
    {
        const auto  friendly  = xi::TargetType::Self | xi::TargetType::Player | xi::TargetType::PlayerParty | xi::TargetType::PlayerAlliance | xi::TargetType::Npc;
        const bool  enemyOnly = (validTargets & xi::TargetType::Enemy) != xi::TargetType::None && (validTargets & friendly) == xi::TargetType::None;
        const auto* PAimed    = castTarget.resolve<CBattleEntity>();
        auto*       PFoe      = POwner->GetBattleTarget();
        const bool  hasFoe    = PFoe != nullptr && PFoe->allegiance == xi::Allegiance::Mob && PFoe->isAlive();
        switch (squad::spelltarget::ForEnemyOnly(enemyOnly, PAimed != nullptr && PAimed->allegiance == xi::Allegiance::Mob, hasFoe))
        {
            case squad::spelltarget::Aim::ToEnemy:
                castTarget = EntityId(PFoe);
                break;
            case squad::spelltarget::Aim::Refuse:
                return std::nullopt;
            case squad::spelltarget::Aim::Keep:
                break;
        }
    }

    const auto PTarget      = castTarget.resolve<CBattleEntity>();
    const auto PSpellFamily = PSpell->getSpellFamily();
    bool       canCast      = true;

    // clang-format off
    PMaster->ForPartyWithTrusts(
        [&](const CBattleEntity* PMember)
    {
        if (IsCompanionCaster(PMember) && PMember->PAI->IsCurrentState<CMagicState>())
        {
            const auto MState = static_cast<CMagicState*>(PMember->PAI->GetCurrentState());

            if (MState)
            {
                const auto MSpell       = MState->GetSpell();
                const auto MTarget      = MState->target().resolve();
                const auto MSpellFamily = MSpell->getSpellFamily();
                const auto MSpellID     = MSpell->getID();

                if (PSpell->isBuff())
                {
                    // (B4, 2026-11-25) trust_cast_gate.h: family 0 is "this spell only", and two mates casting a self-only buff
                    // each on herself (Blink, Aquaveil) no longer wait for each other
                    const auto selfOnly = [](const CSpell* S)
                    {
                        return S->getValidTarget() == xi::TargetType::Self && S->getAOE() != xi::SpellAoe::Radial && S->getSpellGroup() != xi::SpellGroup::Song;
                    };
                    const trust::castgate::Buff want{ .id = static_cast<uint16>(spellid), .family = static_cast<uint16>(PSpellFamily), .selfOnly = selfOnly(PSpell) };
                    const trust::castgate::Buff other{ .id = static_cast<uint16>(MSpellID), .family = static_cast<uint16>(MSpellFamily), .selfOnly = selfOnly(MSpell) };
                    if (trust::castgate::BuffWaits(want, other, PTarget != nullptr && PTarget == MTarget))
                    {
                        canCast = false;
                    }
                }
                if (PSpell->isCure())
                {
                    if (PTarget && PTarget == MTarget && PTarget->GetHPP() > 50)
                    {
                        canCast = false;
                    }
                }
                if (PSpell->isDebuff())
                {
                    if (PSpellFamily == MSpellFamily && spellid <= MSpellID)
                    {
                        canCast = false;
                    }
                }
                if (PSpell->isNa())
                {
                    if (PSpellFamily == MSpellFamily && spellid == MSpellID)
                    {
                        canCast = false;
                    }
                }
            }
        }
    });
    // clang-format on

    if (!canCast)
    {
        return std::nullopt;
    }

    return castTarget;
}

} // namespace gambits::castpolicy
