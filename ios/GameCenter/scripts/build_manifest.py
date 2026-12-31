"""Generate ASC metadata from the checked-in Swift catalog without authentication."""
from __future__ import annotations

import json
import re
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
CORE = ROOT.parent / 'PrismRoll' / 'Core'
BUNDLE = 'com.jonluca.prismroll'


def catalog(name: str) -> list[tuple[str, list[str | int]]]:
    """Pair each Swift enum ID with its metadata, excluding the final counter key path."""
    source = (CORE / f'{name}.swift').read_text()
    rows = {case: json.loads(f'[{fields}]') for case, fields in re.findall(
        r'case \.(\w+):\s*\((.*?),\s*\\\.\w+\)', source, re.DOTALL)}
    return [(suffix, rows[case]) for case, suffix in re.findall(r'case (\w+) = "([^"]+)"', source)]


achievements = [
    {'suffix': suffix, 'id': f'{BUNDLE}.achievement.{suffix}', 'name': name, 'points': points, 'target': target,
     'beforeEarnedDescription': before, 'afterEarnedDescription': after, 'showBeforeEarned': True,
     'repeatable': False, 'image': f'artwork/{suffix}.png'}
    for suffix, (name, points, target, before, after) in catalog('GameCenterAchievement')
]

descriptions = {
    'classic_completed': 'Different Classic mazes completed.',
    'perfect_completed': 'Different regular levels completed with a Perfect solve.',
    'limited_completed': 'Different Limited Moves levels completed.',
    'rush_completed': 'Different Time Rush rounds completed.',
    'daily_completed': 'Different daily mazes completed.',
}
leaderboards = [
    {'suffix': suffix, 'id': f'{BUNDLE}.leaderboard.{suffix}', 'name': name, 'description': descriptions[suffix],
     'formatter': 'INTEGER', 'sort': 'DESC', 'submissionType': 'BEST_SCORE', 'recurring': False,
     'scoreRangeStart': 0, 'scoreRangeEnd': 2_147_483_647, 'formatterSuffix': 'mazes', 'formatterSuffixSingular': 'maze'}
    for suffix, (name,) in catalog('GameCenterLeaderboard')
]

activities: list[dict[str, str | int | list[str]]] = [
    {'suffix': 'classic', 'name': 'Classic Mazes', 'description': 'Follow the color. Find your flow in a Classic maze.',
     'leaderboards': ['classic_completed', 'perfect_completed'],
     'achievements': ['first_maze', 'classic_25', 'classic_100', 'classic_500', 'perfect_1', 'perfect_25', 'perfect_100']},
    {'suffix': 'time_rush', 'name': 'Time Rush', 'description': 'Beat the clock and fill every path before time runs out.',
     'leaderboards': ['rush_completed'], 'achievements': ['rush_10']},
    {'suffix': 'daily', 'name': 'Daily Maze', 'description': 'A fresh maze every day. Roll in and make it yours.',
     'leaderboards': ['daily_completed'], 'achievements': ['daily_1', 'daily_7']},
]
for item in activities:
    item.update(id=f"{BUNDLE}.activity.{item['suffix']}", minimumPlayers=1, maximumPlayers=1,
                supportsPartyCode=False, playStyle='ASYNCHRONOUS', image=f"artwork/activity_{item['suffix']}.png")

manifest = {
    'schemaVersion': 1, 'appId': '6809253424', 'bundleId': BUNDLE,
    'gameCenterDetailId': 'c19f1a60-288d-4cfd-8fba-9fdf3fe8cb58', 'locale': 'en-US',
    'defaultLeaderboard': 'classic_completed', 'publicationPolicy': 'Stage only. Do not create releases or submit for review.',
    'achievements': achievements, 'leaderboards': leaderboards, 'activities': activities,
}
if len(achievements) != 12 or sum(int(x['points']) for x in achievements) != 550 or len(leaderboards) != 5:
    raise ValueError('Swift catalog changed. Review the Game Center metadata before regenerating it.')

if __name__ == '__main__':
    (ROOT / 'catalog.json').write_text(json.dumps(manifest, indent=2) + '\n')
    print('Wrote 12 achievements (550 points), 5 leaderboards, 3 activities')
