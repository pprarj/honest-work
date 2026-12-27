// Copyright (C) 2026 Awrawra
// SPDX-License-Identifier: GPL-3.0-only
// This file is part of Honest Work - Workers of Skyrim, free software under the
// GNU General Public License, version 3. See the LICENSE file at the repository root.

// The picture of each contract, by task id. A task with no picture of its own shows the
// picture of the task it stands for (F40 etapa 17, D460: the regional tasks of The Pale
// take the place of the Whiterun ones and keep their picture).
const PHOTOS: Record<string, string> = {
  labor_firewood: "firewood", iron: "iron", corundum: "corundum",
  silver: "silver", quicksilver: "quicksilver", orichalcum: "orichalcum",
  labor_quarry_stone: "quarry-stone", labor_clay_deposit: "clay-deposit",
  herb_common: "herb-common", herb_tundra: "herb-tundra", herb_rare: "herb-rare",
  hunt_small: "hunt-small",
  cook_simple: "cooking", cook_stew: "cooking", cook_fine: "cooking", cook_feast: "cooking",
  pale_stone: "quarry-stone", pale_clay: "clay-deposit",
  labor_stone: "quarry-stone", pale_goat: "hunt-small",
  hunt_wolf: "hunt-small", hunt_big: "hunt-small",
  labor_sawlog: "firewood", labor_building_materials: "quarry-stone",
  fish_river: "fishing", fish_cold: "fishing", pale_salmon: "fishing",
};

export function contractPhoto(id: string): string | undefined {
  const name = PHOTOS[id.toLowerCase()];
  return name ? `./images/${name}.jpg` : undefined;
}
