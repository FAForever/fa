{% unit xrl0403 %}
Megalith: Experimental Megabot
{% endunit %}
Turn the Megalith's eggs into factories that each build one unit, so that the Megalith can lay several eggs in a row and keep moving instead of being stuck building each unit. Eggs take as much build time as a T3 support factory to make them harder to assist, and the Megalith's buildpower is increased in response. The Banger's egg takes less build time so that producing Bangers isn't slower than before, but it costs the same as the other eggs. This makes Bangers extra inefficient to build due to their low unit cost, since the Megalith shouldn't easily counter air while also being a dominant land experimental (#7592).
- Megalith:
  - Build Power: 45 -> 240 (buildpower for reclaiming stays at 45)
  - Build Range: 2 -> 7
- Eggs:
  - Build Time: 780-2400 -> 3200 (16-48s -> 12s for the Megalith)
  - Build Time of the Banger's egg: 400 -> 2100 (8s for the Megalith, unchanged)
  - Build Power: 0 -> 90
  - Cost: the unit's cost -> 100 mass and 800 energy, plus the unit's cost while it builds
  - Energy Cost of a Brick, with its egg: 17600 -> 14800
  - Time until the first unit: 8-48s -> 17-66s
- Maximum average buildpower while constantly laying eggs (one unit every 12s, or 8s for Bangers):
  - Banger: 98 -> 99
  - T3 Engineer: 99 -> 127
  - Bouncer: 99 -> 244
  - Trebuchet: 100 -> 350
  - Brick: 100 -> 390
