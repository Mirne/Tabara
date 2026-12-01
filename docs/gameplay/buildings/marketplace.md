# Marketplace

One per settlement. Cost 120 wood/80 stone/60 gold, base HP 450.
The Marketplace produces **2 gold per game second** at Wood age and level one.
Local production upgrades multiply the output by 1.08 through level 100.
Construction produces nothing until completed. Show current and next gold per
second, maximum HP, and the local upgrade cost.

The completed Marketplace sells 60 wood or 60 stone for 90 gold per order.
The two purchase buttons sit beside the Marketplace painting. Each displays
the supplies delivered and the gold due. A release charges once, delivers
immediately, and keeps the panel open for another order. These are the
purchase prices from v0.9. Gold production continues during shopping.
Keep the current building cost, HP, one-per-settlement limit and purchased levels.
Destroyed buildings disappear; replacements start at level one.
An exposed Marketplace attracts enemies using the same producer detection range.

Level-one upgrade price: 55 wood / 40 stone / 25 gold. Later upgrade
prices scale by 1.15^(current level - 1), rounded up per resource.

Its local panel shows the current age’s market painting, current and next passive gold per second, maximum HP and the local purchase price. While the market is being built, show zero current production, the completed rate and remaining construction time.

Hall ages also multiply Marketplace HP and passive gold output on top of its
local upgrades, from 1.00 in Wood to 1.70 in Crown.
