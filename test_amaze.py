import json
import unittest
from itertools import pairwise
from pathlib import Path

import numpy as np

from amaze import AmazeGame, AmazeGameLocation, convert2cytoscapeJSON, example_game


def full_game(ball: tuple[int, int]) -> AmazeGame:
    game = AmazeGame(3)
    game.board.fill(1)
    game.board[ball] = 2
    return game


class AmazeGameTests(unittest.TestCase):
    def solution(self, game: AmazeGame) -> list[AmazeGameLocation]:
        path = game.solve_bfs()
        if not path:
            self.fail("Expected a route including the start")
        return path

    def test_invalid_directions_leave_the_game_unchanged(self) -> None:
        game = full_game((0, 0))
        board = game.board.copy()
        invalid: tuple[object, ...] = ("", "invalid", "u", None, [])
        for direction in invalid:
            with self.subTest(direction=direction):
                self.assertRaises(ValueError, game.make_move, direction)
            np.testing.assert_array_equal(game.board, board)
            self.assertFalse(game.traversed.any())
            self.assertEqual(game.ball, (0, 0))

    def test_move_before_graph_uses_marker_and_blocked_move_is_a_no_op(self) -> None:
        game = AmazeGame(3)
        game.board[1] = [1, 2, 1]
        game.make_move("U")
        self.assertEqual(game.ball, (1, 1))
        self.assertFalse(game.traversed.any())
        game.make_move("R")
        np.testing.assert_array_equal(game.board[1], [1, 3, 2])

    def test_example_graph_matches_cytoscape_data(self) -> None:
        saved = Path(__file__).with_name("cyto.json")
        self.assertEqual(json.loads(convert2cytoscapeJSON(example_game().paths)), json.loads(saved.read_text()))

    def test_small_board_graph_starts_at_the_ball_marker(self) -> None:
        game = full_game((1, 1))

        game.generate_graph()

        self.assertEqual(game.ball, (1, 1))
        start = game.nodes[game.ball]
        self.assertIn(start, game.paths)
        for direction, endpoint in {"U": (0, 1), "D": (2, 1), "L": (1, 0), "R": (1, 2)}.items():
            self.assertEqual(start.dirs[direction].index, endpoint)
            self.assertEqual(game.paths[start][start.dirs[direction]]["weight"], 1)

    def test_graph_uses_current_position_when_there_is_no_marker(self) -> None:
        game = AmazeGame(3)
        game.board.fill(1)
        game.ball = (2, 2)

        game.generate_graph()

        self.assertEqual(game.ball, (2, 2))
        self.assertIn(game.nodes[game.ball], game.paths)
        walk = game.solve_dfs()
        self.assertEqual(walk and walk[0].index, (2, 2))

    def test_rebuilding_graph_discards_old_layout_and_uses_moved_ball(self) -> None:
        game = full_game((1, 1))
        game.generate_graph()
        game.make_move("R")
        self.assertEqual(game.ball, (1, 2))

        game.board[[0, 2]] = 0
        game.generate_graph()

        self.assertEqual(game.ball, (1, 2))
        self.assertEqual({node.index for node in game.paths}, {(1, 0), (1, 2)})
        self.assertIsNone(game.nodes[1, 1])
        self.assertEqual(game.nodes[1, 2].dirs["L"].index, (1, 0))
        self.assertEqual(game.paths[game.nodes[1, 2]][game.nodes[1, 0]]["weight"], 2)

    def test_graph_rejects_an_ambiguous_or_blocked_start(self) -> None:
        game = AmazeGame(3)
        with self.assertRaisesRegex(ValueError, "open cell"):
            game.generate_graph()

        game.board[0, 0] = game.board[1, 1] = 2
        with self.assertRaisesRegex(ValueError, "at most one ball"):
            game.generate_graph()

    def test_valid_move_still_slides_to_the_wall_and_marks_its_path(self) -> None:
        game = AmazeGame(4)
        game.board[1] = [2, 1, 1, 0]
        game.generate_graph()

        game.make_move("R")

        self.assertEqual(game.ball, (1, 2))
        np.testing.assert_array_equal(game.board[1], [3, 3, 2, 0])
        np.testing.assert_array_equal(game.traversed[1], [False, True, True, False])

    def test_example_optimum_is_31_swipes(self) -> None:
        self.assertEqual(len(self.solution(example_game())) - 1, 31)

    def test_forced_corridors_retain_a_required_cell_after_reduction(self) -> None:
        game = AmazeGame(3)
        game.board[:] = [[2, 0, 0], [1, 1, 0], [1, 1, 0]]

        # Every route to the upper-right cell already covers the other three.
        self.assertEqual([node.index for node in self.solution(game)], [(0, 0), (2, 0), (2, 1), (1, 1)])
        game.make_move("D")
        game.make_move("U")
        self.assertEqual(len(self.solution(game)) - 1, 3)

        # Both remaining cells are first painted by the same swipe. Each
        # implies the other, but the solver still has to require one of them.
        game.board[1:, :2] = [[1, 3], [1, 3]]
        self.assertEqual([node.index for node in self.solution(game)], [(0, 0), (2, 0)])

    def test_shortest_solution_paints_the_last_corridor_even_after_visiting_every_stop(self) -> None:
        game = AmazeGame(3)
        game.board[:] = [[2, 1, 1], [1, 0, 1], [1, 1, 1]]
        game.generate_graph()
        board = game.board.copy()

        path = self.solution(game)

        # Each swipe covers one side of the ring. Three swipes visit every
        # stop but leave the middle cell of the fourth side unpainted.
        self.assertEqual(len(path) - 1, 4)
        self.assertIs(path[0], path[-1])
        self.assertEqual(game.solve_dfs(), path)
        np.testing.assert_array_equal(game.board, board)
        self.assertFalse(game.traversed.any())
        for i, (source, target) in enumerate(pairwise(path)):
            direction = next(d for d, node in source.dirs.items() if node is target)
            game.make_move(direction)
            self.assertEqual(game.ball, target.index)
            self.assertEqual(len(self.solution(game)) - 1, 3 - i)
        self.assertFalse((game.board == 1).any())
        self.assertEqual(game.solve_bfs(), [path[-1]])

    def test_solution_from_current_position_counts_only_unpainted_cells(self) -> None:
        game = AmazeGame(10)
        game.ball = (9, 0)
        game.board[9] = [1, 3, 3, 3, 3, 1, 1, 1, 1, 3]
        game.board[8, 0] = 3

        path = self.solution(game)

        # The start has no marker. A single long swipe paints every missing
        # tile, and no detour to the already-painted side path is necessary.
        self.assertEqual([node.index for node in path], [(9, 0), (9, 9)])
        game.make_move("R")
        self.assertEqual(game.solve_bfs(), [path[-1]])

    def test_solver_rejects_unreachable_cells_and_incompatible_routes(self) -> None:
        game = full_game((0, 0))
        self.assertIsNone(game.solve_bfs())  # No edge ever crosses the center.

        # Each arm can be painted individually, but leaving the center
        # commits the ball to one axis for every subsequent swipe.
        game.board[:] = [[0, 1, 0], [1, 2, 1], [0, 1, 0]]
        game.generate_graph()
        self.assertIsNone(game.solve_bfs())
        self.assertIsNone(game.solve_dfs())


if __name__ == "__main__":
    unittest.main()
