"""Independently replay saved Classic routes and compare the bundled Swift table."""

import argparse
import base64
import json
import re
from pathlib import Path
from typing import TypedDict

IOS = Path(__file__).resolve().parent.parent
DIRECTIONS = {"up": (-1, 0), "down": (1, 0), "left": (0, -1), "right": (0, 1)}
DIRECTION_ORDER = tuple(DIRECTIONS)
SWIFT_ENTRY = re.compile(
    r"Entry\(width: (\d+), height: (\d+), startIndex: (\d+), "
    r"mask0: (0x[0-9a-f]+), mask1: (0x[0-9a-f]+), "
    r"mask2: (0x[0-9a-f]+), mask3: (0x[0-9a-f]+), "
    r"minimumMoves: (\d+)\), // Level (\d+)"
)
Cell = tuple[int, int]
Grid = TypedDict("Grid", {"width": int, "height": int, "startIndex": int, "openCells": list[int]})
Proof = TypedDict("Proof", {"number": int, "minimumMoves": int, "grid": Grid, "route": list[str]})


def require(condition: bool, message: str) -> None:
    if not condition:
        raise ValueError(message)


def verify_route(entry: Proof) -> tuple[int, ...]:
    number = entry["number"]
    grid = entry["grid"]
    width, height, start = grid["width"], grid["height"], grid["startIndex"]
    require(all(type(value) is int for value in (number, width, height, start)), "Noninteger grid identity")
    require(1 <= number <= 1_000 and 1 <= width <= 16 and 1 <= height <= 16, f"Invalid dimensions: {number}")
    indices = grid["openCells"]
    require(all(type(index) is int for index in indices), f"Noninteger cell: {number}")
    require(indices == sorted(set(indices)), f"Duplicate or unordered cells: {number}")
    cells = {divmod(index, 16) for index in indices}
    require(all(0 <= row < height and 0 <= column < width for row, column in cells), f"Cell outside grid: {number}")
    position = divmod(start, 16)
    require(position in cells, f"Start is not open: {number}")
    route = entry["route"]
    moves = entry["minimumMoves"]
    require(type(moves) is int and isinstance(route, list) and len(route) == moves, f"Invalid route length: {number}")
    replay(number, cells, position, route)
    return tuple(indices)


def replay(number: int, cells: set[Cell], position: Cell, route: list[str]) -> None:
    painted = {position}
    for direction in route:
        require(len(painted) < len(cells), f"Route continued after completion: {number}")
        require(isinstance(direction, str) and direction in DIRECTIONS, f"Unknown direction: {number}")
        delta_row, delta_column = DIRECTIONS[direction]
        before = position
        while (next_cell := (position[0] + delta_row, position[1] + delta_column)) in cells:
            position = next_cell
            painted.add(position)
        require(position != before, f"Blocked swipe: {number}")
    require(painted == cells, f"Route leaves unpainted cells: {number}")


def unpack(data: bytes, count: int, number: int) -> list[str]:
    bits = int.from_bytes(data, "little")
    require(bits >> (2 * count) == 0, f"Nonzero route padding: {number}")
    return [DIRECTION_ORDER[(bits >> (2 * i)) & 3] for i in range(count)]


def verify_swift(entries: list[Proof], path: Path) -> None:
    source = path.read_text()
    matches = SWIFT_ENTRY.findall(source)
    require(len(matches) == len(entries), "Swift table does not contain the exact number of proof entries")

    def table(name: str) -> list[bytes]:
        pattern = rf'static let {name}Stride = (\d+)\s+static let encoded{name.title()}s = """(.*?)"""'
        match = re.search(pattern, source, re.DOTALL)
        if not match:
            raise ValueError(f"Missing bundled {name}s")
        size = int(match[1])
        packed = base64.b64decode("".join(match[2].split()), validate=True)
        require(size > 0 and len(packed) == size * len(entries), f"Invalid {name} table length")
        return [packed[i:i + size] for i in range(0, len(packed), size)]

    routes, solutions = table("route"), table("solution")
    require(len(solutions[0]) > 1, "Invalid gameplay stride")
    require(len(routes[0]) == (max(entry["minimumMoves"] for entry in entries) + 3) // 4, "Invalid route stride")
    for proof, fields, route, gameplay in zip(entries, matches, routes, solutions, strict=True):
        grid = proof["grid"]
        expected_masks = [0] * 4
        for index in grid["openCells"]:
            expected_masks[index // 64] |= 1 << (index % 64)
        actual = tuple(int(value, 0) for value in fields)
        expected = (grid["width"], grid["height"], grid["startIndex"], *expected_masks,
                    proof["minimumMoves"], proof["number"])
        require(actual == expected, f"Swift geometry/count differs from proof: {proof['number']}")
        number = proof["number"]
        require(unpack(route, proof["minimumMoves"], number) == proof["route"], f"Swift direction differs from proof: {number}")

        # Gameplay solutions can take longer than the exact hint routes.
        count = gameplay[0]
        require(proof["minimumMoves"] <= count <= 4 * (len(gameplay) - 1), f"Invalid gameplay length: {number}")
        directions = unpack(gameplay[1:], count, number)
        replay(number, {divmod(i, 16) for i in grid["openCells"]}, divmod(grid["startIndex"], 16), directions)


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--proofs", type=Path, default=IOS / "Validation/PerfectCounts/classic-1-1000.json")
    parser.add_argument("--swift", type=Path, default=IOS / "PrismRoll/Core/MazePerfectMoveCatalog+Generated.swift")
    parser.add_argument("--allow-partial", action="store_true", help="Replay a generation checkpoint without checking the final Swift table")
    args = parser.parse_args()
    artifact = json.loads(args.proofs.read_text())
    require(type(artifact["schemaVersion"]) is int and artifact["schemaVersion"] == 1, "Unsupported proof schema")
    require(artifact["catalog"] == "Classic / endless / levels 1...1000", "Unexpected catalog")
    require(artifact["coordinateEncoding"] == "row * 16 + column", "Unsupported coordinates")
    entries: list[Proof] = artifact["entries"]
    numbers = [entry["number"] for entry in entries]
    require(numbers == sorted(set(numbers)), "Duplicate or unordered level numbers")
    if not args.allow_partial:
        require(numbers == list(range(1, 1_001)), "Expected every Classic level from 1 through 1000")
    by_shape: dict[tuple[int, ...], int] = {}
    for entry in entries:
        shape = verify_route(entry)
        require(shape not in by_shape, f"Repeated wall layout: levels {by_shape.get(shape)} and {entry['number']}")
        by_shape[shape] = entry["number"]
    if not args.allow_partial:
        verify_swift(entries, args.swift)
    suffix = "checkpoint routes" if args.allow_partial else "routes and exact Swift table entries"
    print(f"Verified {len(entries)} Classic {suffix}; {len(by_shape)} distinct grids; {sum(e['minimumMoves'] for e in entries)} legal swipes")


if __name__ == "__main__":
    main()
