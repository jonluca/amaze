import json
from collections import deque
from itertools import pairwise

import networkx as nx
import numpy as np
from termcolor import colored


DIRECTIONS = {"U": (-1, 0), "D": (1, 0), "L": (0, -1), "R": (0, 1)}


def convert2cytoscapeJSON(graph):
    return json.dumps({
        "nodes": [{"data": {"id": str(node), "label": str(node)}} for node in graph],
        "edges": [
            {"data": {"id": f"{source}{target}", "source": str(source), "target": str(target)}}
            for source, target in graph.edges
        ],
    })


class AmazeGameLocation:

    def __init__(self, index):
        self.index = index
        self.dirs = dict.fromkeys(DIRECTIONS)

    def __str__(self):
        return str(self.index)


class AmazeGame:

    def __init__(self, board_size):
        self.board_size = board_size
        self.board = np.zeros((board_size, board_size), dtype=np.uint8)
        self.nodes = np.empty((board_size, board_size), dtype=object)
        self.traversed = np.zeros_like(self.board, dtype=bool)
        self.paths = nx.DiGraph()
        self.ball = (0, 0)
        self.last_loc = None

    def generate_graph(self):
        ball_cells = np.argwhere(self.board == 2)
        if len(ball_cells) > 1:
            raise ValueError("The board must contain at most one ball")
        ind = tuple(int(value) for value in ball_cells[0]) if len(ball_cells) else self.ball
        if not self.is_move_possible(ind):
            raise ValueError("The ball must start on an open cell")
        self.ball = ind
        self.nodes.fill(None)
        self.paths.clear()
        start = self.nodes[ind] = AmazeGameLocation(ind)
        self.paths.add_node(start)
        pending = [start]
        while pending:
            source = pending.pop()
            for letter, (dr, dc) in DIRECTIONS.items():
                row, column = source.index
                cells = [source.index]
                while self.is_move_possible((row + dr, column + dc)):
                    row += dr
                    column += dc
                    cells.append((row, column))
                if len(cells) == 1:
                    continue
                stop = cells[-1]
                target = self.nodes[stop]
                if target is None:
                    target = self.nodes[stop] = AmazeGameLocation(stop)
                    pending.append(target)
                source.dirs[letter] = target
                self.paths.add_edge(source, target, weight=len(cells) - 1, cells=tuple(cells))
        self.last_loc = source.index

    def print_board(self):
        symbols = [colored("X", "white"), colored(".", "red"), colored("O", "blue"), colored("Y", "green")]
        for row in self.board:
            print("".join(symbols[int(cell)] for cell in row))
        print()

    def save_cyto(self):
        if not self.paths:
            self.generate_graph()
        with open("cyto.json", "w") as out:
            out.write(convert2cytoscapeJSON(self.paths))

    def is_move_possible(self, move):
        row, column = move
        return 0 <= row < self.board_size and 0 <= column < self.board_size and self.board[move] != 0

    def make_move(self, letter):
        if not isinstance(letter, str) or letter not in DIRECTIONS:
            raise ValueError("Direction must be U, D, L, or R")
        if not self.paths:
            self.generate_graph()
        source = self.nodes[self.ball]
        target = source.dirs[letter]
        if target is None:
            return

        self.board[self.ball] = 3
        for cell in self.paths[source][target]["cells"][1:]:
            self.board[cell] = 3
            self.traversed[cell] = True
        self.ball = target.index
        self.board[self.ball] = 2

    def solve_dfs(self):
        """Prefer a complete shortest solution, retaining the legacy stop walk on impossible boards."""
        solution = self.solve_bfs()
        if solution is not None:
            return solution

        walk = [self.nodes[self.ball]]
        visited = set(walk)
        for node in (self.nodes[self.last_loc], *self.paths):
            if node in visited:
                continue
            try:
                segment = nx.dijkstra_path(self.paths, walk[-1], node)
            except nx.NetworkXNoPath:
                return None
            walk.extend(segment[1:])
            visited.update(segment)
        return walk

    def _coverage_requirements(self, edges, outgoing, start):
        """Represent each unpainted cell by the set of swipes that cover it."""
        painters = {tuple(cell): 0 for cell in np.argwhere(self.board == 1)}
        # The ball's cell is painted even on boards that use self.ball without a 2 marker.
        painters.pop(self.ball, None)
        for i, (_, _, cells) in enumerate(edges):
            bit = 1 << i
            for cell in cells:
                if cell in painters:
                    painters[cell] |= bit
        if 0 in painters.values():
            return None

        # If every swipe painting A also paints B, tracking A suffices. As
        # integers, strict subsets always sort before their supersets.
        required = []
        for choices in sorted(set(painters.values())):
            if not any(choices & other == other for other in required):
                required.append(choices)

        # Avoid swipes painting A. If B can no longer be painted from the
        # current start, every route covering B must also cover A. Remove
        # one at a time so mutually implied cells keep a representative.
        for avoid in required.copy():
            reachable = 0
            seen = {start}
            queue = [start]
            for node in queue:
                for target, edge in outgoing[node]:
                    if edge & avoid:
                        continue
                    reachable |= edge
                    if target not in seen:
                        seen.add(target)
                        queue.append(target)
            if any(other != avoid and (other & reachable) == 0 for other in required):
                required.remove(avoid)
        return required

    def solve_bfs(self):
        """Return the fewest-swipe path including the start, or None if coverage is impossible."""
        if not self.paths:
            self.generate_graph()

        nodes = list(self.paths)
        index = {node: i for i, node in enumerate(nodes)}
        start = index[self.nodes[self.ball]]
        edges = list(self.paths.edges(data="cells"))
        outgoing = [[] for _ in nodes]
        for i, (source, target, _) in enumerate(edges):
            outgoing[index[source]].append((index[target], 1 << i))

        required = self._coverage_requirements(edges, outgoing, start)
        if required is None:
            return None
        if not required:
            return [nodes[start]]

        # Pack the stop into the low bits and unpainted requirements above
        # it. A swipe replaces the stop and clears the bits it covers.
        width = (len(nodes) - 1).bit_length()
        stop_mask = (1 << width) - 1
        moves = [[] for _ in nodes]
        for source, choices in enumerate(outgoing):
            for target, edge in choices:
                paint = sum(1 << j for j, options in enumerate(required) if options & edge)
                moves[source].append((target, ~(stop_mask | (paint << width))))

        remaining = (1 << len(required)) - 1
        initial = start | (remaining << width)
        queue = deque([initial])
        parent = {initial: None}
        while queue:
            state = queue.popleft()
            if state <= stop_mask:
                path = []
                while state is not None:
                    path.append(nodes[state & stop_mask])
                    state = parent[state]
                path.reverse()
                return path
            for target, keep in moves[state & stop_mask]:
                child = target | (state & keep)
                if child not in parent:
                    parent[child] = state
                    queue.append(child)
        return None


def replay(game):
    solution = game.solve_bfs()
    if solution is None:
        print("No solution")
        return
    moves = []
    for number, (source, target) in enumerate(pairwise(solution), 1):
        letter = next(d for d, node in source.dirs.items() if node is target)
        print(f"Move number {number}, move {letter}")
        moves.append(letter)
        game.make_move(letter)
        game.print_board()
    print(*moves, sep="\n")


def example_game():
    amaze = AmazeGame(13)
    # 0 = wall, 1 = path, 2 = ball
    amaze.board = np.array([[1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1], [1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 0, 1],
                            [0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1, 0, 1], [0, 0, 0, 0, 0, 0, 0, 0, 0, 1, 1, 0, 1],
                            [1, 1, 1, 1, 1, 1, 1, 1, 0, 1, 1, 0, 1], [1, 1, 0, 1, 1, 1, 1, 1, 0, 1, 1, 0, 1],
                            [1, 1, 0, 1, 0, 0, 0, 0, 0, 1, 0, 0, 1], [1, 1, 0, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1],
                            [1, 1, 0, 0, 0, 0, 0, 1, 1, 1, 1, 1, 1], [0, 0, 0, 0, 0, 0, 0, 1, 0, 1, 0, 1, 0],
                            [1, 1, 1, 1, 0, 0, 0, 1, 0, 1, 0, 1, 0], [1, 1, 0, 1, 0, 0, 0, 1, 0, 1, 0, 1, 0],
                            [2, 1, 0, 1, 1, 1, 1, 1, 0, 1, 1, 1, 0]])
    amaze.generate_graph()
    return amaze


def main():
    amaze = example_game()
    amaze.print_board()
    replay(amaze)


if __name__ == "__main__":
    main()
