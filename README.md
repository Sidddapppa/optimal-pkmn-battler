# Inspiration
With the Pokemon universe ever-expanding both in the modding community as well as in the mainline games, I've sought to create an optimal pokemon battler that aims to reduce the complexity of calculating lines for pokemon battles. Many other battlers built by the community focus on the competitive scene where battles are done against other players. This battler, however, is targeted towards the actual games themselves meaning there's a clearly obvious mechanic to exploit: **Enemy AI**.


# Approach
The method I'll be utilizing for building the most optimal path is a combination of a decision tree builder along with some scoring function for selecting desirable nodes in the tree. MCTS (Monte Carlo Tree Search) is a quite similar approach used for a variety of other games that is available as a reference for how I'll be designing my algorithim. My process boils down to the following steps:

1. Exhaust the decision tree from the selected root up to a certain depth where child nodes are transitions from that selecte node (moves, switches, box switches, etc.)
2. Utilizing a scoring method that calculates a score for any 2-node pairs
3. Aggregte all scores for a sub-tree and prune any sub-trees that don't reach a high enough score
4. Repeat for the children as the new selected roots

This process is quite concise and doesn't provide a full scope into the technicalities behind some decision. Suffice it to say though, it should provide a general construct to my approach with deeper explanations coming later in documentation.


# Modules
The project is a unified native Zig 0.17 application divided into 4 areas and 3 dependencies:
1. _Tree (`src/gen1/tree/`)_ - Decision tree builder that handles generation, scoring, and pruning of battle transitions
2. _Import, Graph & State (`src/gen1/{import,graph,state}.zig`)_ - Native Showdown/JSON team parsing, `zigraph` inline SVG tree rendering with Pokémon sprites, and thread-safe battle state
3. _Train/Generate (`src/gen1/model/`)_ - Random generation of training data for Linear Regression Model
4. _Web (`src/web/`)_ - Native [Ziex](https://github.com/ziex-dev/ziex) server and `.zx` SSR UI components serving the dashboard and static assets directly from Zig
5. _Dependencies_ - [`@engine/pkmn`](https://github.com/pkmn/engine) for game mechanics, [`ziex`](https://github.com/ziex-dev/ziex) for native SSR web serving, and [`zigraph`](https://github.com/AshutoshMahala/zigraph) for hierarchical SVG graph layout

# Running Locally
Requires Zig `0.17.x`.

```bash
# Run in development mode (with hot reload)
zig build dev

# Build and run the optimized production server (http://localhost:3000)
zig build serve

# Run unit tests (import parser & SVG graph rendering)
zig build unit-test

# Run interactive Gen 1 battle tree test runner
zig build test
```

# Screenshot of Dashboard
![image](https://github.com/user-attachments/assets/27b7a847-ead5-472a-bb96-300839581dd9)
