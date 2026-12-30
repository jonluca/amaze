# AmazeSolver

The repository now also includes **[Prism Roll for iOS](ios/README.md)**: a native 3D maze-painting game with unlimited, timed, and limited-move modes, daily challenges and streaks, collectible coins, 18 ball skins, four world themes, rewarded ads, and Game Center/StoreKit integration. Open `ios/PrismRoll.xcodeproj` to play in the simulator. The original solver and its notes remain below.

There is a pretty fun game called "Amaze!!!", [iOS link](https://itunes.apple.com/us/app/amaze/id1452526406?mt=8), in which the premise is to cover a full game board with paint.

I have been playing it somewhat obsessively while traveling for the past few months (as seen by the fact that I'm on level 14073 - don't mind that, though, as the levels actually reset and wrap around to the beginning after a hundred or so, which was a disappointment).

![screenshot](screenshot.jpg)

I wanted to see if I could come up with an algorithm and representation of the game in Python.

## Rules

You start as a ball placed on the grid. You can swipe in 4 directions - up, down, left and right.

You travel as far on the grid as possible in that direction. Below you can see the progression of 4 turns.

Initial board, a move right, a move up, and a move right.

![initial game](screen1.png)

The goal is to completely cover the board in paint.

The game itself is trivial (and in fact I wish it was harder, perhaps a limitation on the number of moves, or the amount of paint you can lay down, or a timer). So trivial, in fact, that I recreated it in javascript to play around with it. I adapted some of the code from [here](http://jsfiddle.net/n8j1s/4y22135r/) and made it a little more functional and changed it to Amaze!!!.

## Python solver

Use Python 3.10+ and install the dependencies in a virtual environment.

```sh
python3 -m pip install numpy networkx termcolor
python3 -m unittest
python3 amaze.py
```

The example takes **31 swipes**. Open [index.html](index.html) and paste the final
list of directions into the instructions box to replay it, or use the arrow keys.
To view the graph, run `python3 -m http.server --bind 127.0.0.1` from this directory
and open [graph.html](http://127.0.0.1:8000/graph.html).

For a custom board, set `game.board` on an `AmazeGame(size)` instance using 0 for
walls, 1 for unpainted cells, 2 for the ball and 3 for painted cells. Call
`game.solve_bfs()` to get a list of stops including the start, or `None` if no
route covers the board. You can solve again after `make_move()`. Call
`generate_graph()` after editing the layout or relocating the ball manually.

Each swipe costs one move and paints every cell it crosses. If avoiding cell A
makes cell B unreachable, any route that paints B also paints A. The solver
uses this rule to reduce the example's 101 unpainted cells to 7 requirements.
Breadth-first search packs the current stop and the remaining requirements
into one integer, so a route can revisit a stop with different paint coverage.
The number of states can still grow exponentially on large boards.

The legacy `solve_dfs()` may return a walk between stops on impossible boards.
Use `solve_bfs()` to check solvability.

## Original notes

I wanted to see how easy it would be to build an AI that would A) solve the puzzle and B) see if I could find a way to actually find the *optimal* solution. The latter seems significantly more difficult than the former.

Note: After giving this some more thought I realized it's just a modification of the traveling salesman problem... What a bummer, to find out the problem you're trying to find an optimal solution to is NP hard.

We can model our moves as a directed graph. You can't actually stop at every position on the board. You can make each valid ending point a node, and the outgoing four cardinal directions can be the edges to other valid ending nodes.

It's still not clear to me if you *have* to visit every node, but you do have to visit (traverse over) every empty block. We might be able to abstract over this - since we know every level in the game is solvable, simply visiting all valid locations encompasses every valid path.

If a nodes final location is on the path of two other nodes, you don't need to visit that node, but you might have to visit that node to clear the blocks on that nodes path?

The graph for the first example is below. The node names are the indices of the board on a 2D array. The board is 13x13, and the starting position is (12,0)

![graph](graph.png)
