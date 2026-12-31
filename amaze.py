from __future__ import annotations

import json
from collections import deque
from itertools import pairwise
from pathlib import Path

import networkx as nx
import numpy as np
from termcolor import colored

Cell = tuple[int, int]
DIRECTIONS = {"U": (-1, 0), "D": (1, 0), "L": (0, -1), "R": (0, 1)}


def convert2cytoscapeJSON(graph: nx.DiGraph[AmazeGameLocation]) -> str:
    return json.dumps({
        "nodes": [{"data": {"id": str(node), "label": str(node)}} for node in graph],
        "edges": [
            {"data": {"id": f"{source}{target}", "source": str(source), "target": str(target)}}
            for source, target in graph.edges
        ],
    })


class AmazeGameLocation:
    def __init__(self, index: Cell) -> None:
        self.index = index
        self.dirs: dict[str, AmazeGameLocation | None] = dict.fromkeys(DIRECTIONS)

    def __str__(self) -> str:
        return str(self.index)


class AmazeGame:
    def __init__(self, board_size: int) -> None:
        self.board_size = board_size
        self.board = np.zeros((board_size, board_size), dtype=np.uint8)
        self.nodes = np.empty((board_size, board_size), dtype=object)
        self.traversed = np.zeros_like(self.board, dtype=bool)
        self.paths: nx.DiGraph[AmazeGameLocation] = nx.DiGraph()
        self.ball = (0, 0)
        self.last_loc: Cell | None = None

    def generate_graph(self) -> None:
        ball_cells = np.argwhere(self.board == 2)
        if len(ball_cells) > 1:
            raise ValueError("The board must contain at most one ball")
        ind = (int(ball_cells[0, 0]), int(ball_cells[0, 1])) if len(ball_cells) else self.ball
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
            self.last_loc = source.index
            for letter, (dr, dc) in DIRECTIONS.items():
                cells = [source.index]
                while self.is_move_possible(step := (cells[-1][0] + dr, cells[-1][1] + dc)):
                    cells.append(step)
                if len(cells) == 1:
                    continue
                stop = cells[-1]
                target = self.nodes[stop]
                if target is None:
                    target = self.nodes[stop] = AmazeGameLocation(stop)
                    pending.append(target)
                source.dirs[letter] = target
                self.paths.add_edge(source, target, weight=len(cells) - 1, cells=tuple(cells))

    def print_board(self) -> None:
        symbols = [colored("X", "white"), colored(".", "red"), colored("O", "blue"), colored("Y", "green")]
        for row in self.board:
            print("".join(symbols[int(cell)] for cell in row))
        print()

    def save_cyto(self) -> None:
        self._ensure_graph()
        Path("cyto.json").write_text(convert2cytoscapeJSON(self.paths))

    def _ensure_graph(self) -> None:
        if not self.paths:
            self.generate_graph()

    def is_move_possible(self, move: Cell) -> bool:
        row, column = move
        return 0 <= row < self.board_size and 0 <= column < self.board_size and bool(self.board[move])

    def make_move(self, letter: str) -> None:
        if not isinstance(letter, str) or letter not in DIRECTIONS:
            raise ValueError("Direction must be U, D, L, or R")
        self._ensure_graph()
        source: AmazeGameLocation = self.nodes[self.ball]
        target = source.dirs[letter]
        if target is None:
            return

        self.board[self.ball] = 3
        for cell in self.paths[source][target]["cells"][1:]:
            self.board[cell] = 3
            self.traversed[cell] = True
        self.ball = target.index
        self.board[self.ball] = 2

    def solve_dfs(self) -> list[AmazeGameLocation] | None:
        """Prefer a complete shortest solution, retaining the legacy stop walk on impossible boards."""
        solution = self.solve_bfs()
        if solution is not None:
            return solution

        walk: list[AmazeGameLocation] = [self.nodes[self.ball]]
        last: AmazeGameLocation = self.nodes[self.last_loc or self.ball]
        for node in (last, *self.paths):
            if node in walk:
                continue
            try:
                segment = nx.dijkstra_path(self.paths, walk[-1], node)
            except nx.NetworkXNoPath:
                return None
            walk.extend(segment[1:])
        return walk

    def solve_bfs(self) -> list[AmazeGameLocation] | None:
        """Return the fewest-swipe path including the start, or None if coverage is impossible."""
        self._ensure_graph()
        start: AmazeGameLocation = self.nodes[self.ball]
        bits = {(int(r), int(c)): 1 << i for i, (r, c) in enumerate(np.argwhere(self.board == 1))}
        bits.pop(self.ball, None)

        # Intersect the paint guaranteed on every path to each stop and cell.
        # A new path can only shrink these sets. Unreachable cells keep the full mask.
        remaining = sum(bits.values())
        implied = dict.fromkeys(bits, remaining)
        forced = dict.fromkeys(self.paths, remaining)
        forced[start] = 0
        pending = [start]
        for node in pending:
            for stop, edge in self.paths[node].items():
                cells: tuple[Cell, ...] = edge["cells"]
                painted = forced[node] | sum(bits.get(cell, 0) for cell in cells)
                for cell in cells:
                    if cell in implied:
                        implied[cell] &= painted
                if forced[stop] & ~painted:
                    forced[stop] &= painted
                    pending.append(stop)

        # Keep one representative for mutually implied cells.
        for cell, bit in bits.items():
            if remaining & bit:
                remaining &= ~implied[cell] | bit

        # Pack only the remaining requirements above the stop index.
        nodes = list(self.paths)
        index = {node: i for i, node in enumerate(nodes)}
        width = (len(nodes) - 1).bit_length()
        stop_mask = (1 << width) - 1
        required = (cell for cell, bit in bits.items() if remaining & bit)
        masks = {cell: 1 << (i + width) for i, cell in enumerate(required)}

        def keep(cells: tuple[Cell, ...]) -> int:
            return ~(stop_mask | sum(masks.get(cell, 0) for cell in cells))

        moves = [[(index[target], keep(edge["cells"])) for target, edge in self.paths[node].items()] for node in nodes]
        initial = index[start] | sum(masks.values())
        queue = deque([initial])
        parent = {initial: initial}
        while queue:
            state = queue.popleft()
            if state <= stop_mask:
                path = [nodes[state]]
                while state != initial:
                    state = parent[state]
                    path.append(nodes[state & stop_mask])
                return path[::-1]
            for target, mask in moves[state & stop_mask]:
                child = target | (state & mask)
                if child not in parent:
                    parent[child] = state
                    queue.append(child)
        return None


def replay(game: AmazeGame) -> None:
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


def example_game() -> AmazeGame:
    amaze = AmazeGame(13)
    # 0 = wall, 1 = path, 2 = ball
    amaze.board[:] = [[1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1], [1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 0, 1],
                     [0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1, 0, 1], [0, 0, 0, 0, 0, 0, 0, 0, 0, 1, 1, 0, 1],
                     [1, 1, 1, 1, 1, 1, 1, 1, 0, 1, 1, 0, 1], [1, 1, 0, 1, 1, 1, 1, 1, 0, 1, 1, 0, 1],
                     [1, 1, 0, 1, 0, 0, 0, 0, 0, 1, 0, 0, 1], [1, 1, 0, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1],
                     [1, 1, 0, 0, 0, 0, 0, 1, 1, 1, 1, 1, 1], [0, 0, 0, 0, 0, 0, 0, 1, 0, 1, 0, 1, 0],
                     [1, 1, 1, 1, 0, 0, 0, 1, 0, 1, 0, 1, 0], [1, 1, 0, 1, 0, 0, 0, 1, 0, 1, 0, 1, 0],
                     [2, 1, 0, 1, 1, 1, 1, 1, 0, 1, 1, 1, 0]]
    amaze.generate_graph()
    return amaze


def main() -> None:
    amaze = example_game()
    amaze.print_board()
    replay(amaze)


if __name__ == "__main__":
    main()
