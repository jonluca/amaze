#!/usr/bin/env python3
"""Create missing Game Center catalog entries; never releases or submits content.

Existing metadata must match the manifest. Use --verify-only for read-only checks.
Authentication is handled entirely by the installed asc CLI/keychain.
"""
import argparse
import hashlib
import json
import subprocess
import time
from datetime import datetime, timezone
from pathlib import Path
from urllib.parse import urlencode
from urllib.request import Request, urlopen

ROOT = Path(__file__).resolve().parents[1]
CATALOG = json.loads((ROOT / 'catalog.json').read_text())
APP = CATALOG['appId']
LOCALE = CATALOG['locale']


def asc(*parts, allow_missing=False):
    command = ['asc', 'game-center', *map(str, parts), '--output', 'json']
    result = subprocess.run(command, capture_output=True, text=True, timeout=120)
    if result.returncode:
        if allow_missing and ('not found' in result.stderr.lower() or '404' in result.stderr):
            return {'data': None}
        raise RuntimeError(f"{' '.join(command)} failed with exit status {result.returncode}")
    return json.loads(result.stdout) if result.stdout.strip() else {}


def matches(actual, expected, context):
    for key, value in expected.items():
        if actual.get(key) != value:
            raise RuntimeError(f'{context}: {key}: remote={actual.get(key)!r}, expected={value!r}')


def verify_artwork(query, path, remote, *, wide):
    for attempt in range(16):
        if not remote or attempt:
            remote = asc(*query).get('data') or {}
        attrs = remote.get('attributes', {})
        state = (attrs.get('assetDeliveryState') or {}).get('state')
        if state == 'COMPLETE' and attrs.get('imageAsset'):
            break
        if state == 'FAILED' or attempt == 15:
            raise RuntimeError(f'Asset processing {state or "incomplete"}: {path}')
        time.sleep(2)
    image = ROOT / path
    dimensions = {'width': 3840, 'height': 2160} if wide else {'width': 1024, 'height': 1024}
    matches(attrs['imageAsset'], dimensions, path)
    matches(attrs, {'fileName': image.name, 'fileSize': image.stat().st_size}, path)
    return {'id': remote['id'], 'fileName': image.name, **dimensions, 'state': state,
            'sha256': hashlib.sha256(image.read_bytes()).hexdigest()}


def existing_items(group):
    items = asc(group, 'list', '--app', APP, '--paginate')['data']
    return {entry['attributes']['vendorIdentifier']: entry for entry in items}


def staged_versions(group, flag, resource_id, vendor_id):
    versions = asc(group, 'v2', 'versions', 'list', flag, resource_id)['data']
    states = [version['attributes']['state'] for version in versions]
    if not states or any(state != 'PREPARE_FOR_SUBMISSION' for state in states):
        raise RuntimeError(f"Unexpected publication state {vendor_id}: {states}")
    if asc(group, 'releases', 'list', flag, resource_id)['data']:
        raise RuntimeError(f"Unexpected release records for {vendor_id}")
    return [{'id': version['id'], **version['attributes']} for version in versions]


class CatalogStager:
    def __init__(self, *, verify_only=True):
        self.verify_only = verify_only

    def mutate(self, *parts):
        if self.verify_only:
            raise RuntimeError(f"Missing catalog resource (verify-only): {' '.join(map(str, parts))}")
        return asc(*parts)

    def resource(self, group, existing, item, expected, *options):
        remote = existing.get(item['id'])
        if remote is None:
            remote = self.mutate(group, 'create', '--app', APP, '--reference-name', item['name'],
                                 '--vendor-id', item['id'], *options)['data']
        matches(remote['attributes'], {'referenceName': item['name'], **expected}, item['id'])
        return remote

    def localization_id(self, group, item, flag, parent_id, **fields):
        parent = (flag, parent_id)
        entries = asc(group, 'localizations', 'list', *parent, '--paginate')['data']
        loc = next((entry for entry in entries if entry['attributes']['locale'] == LOCALE), None)
        if loc is None:
            options = [value for key, option in fields.items() for value in (option, item[key])]
            loc = self.mutate(group, 'localizations', 'create', *parent, '--locale', LOCALE,
                              '--name', item['name'], *options)['data']
        matches(loc['attributes'], {key: item[key] for key in ('name', *fields)}, item['id'] + ' localization')
        return loc['id']

    def apple_api(self, path, method='GET', payload=None):
        if method != 'GET' and self.verify_only:
            raise RuntimeError(f'Missing catalog resource (verify-only): {path}')
        # Keep the short-lived bearer token in memory; never print or persist it.
        token_result = subprocess.run(['asc', 'auth', 'token', '--confirm', '--output', 'text'], capture_output=True, text=True, check=True)
        headers = {'Authorization': 'Bearer '+token_result.stdout.strip()}
        body = None
        if payload is not None:
            headers['Content-Type'] = 'application/json'
            body = json.dumps(payload).encode()
        request = Request('https://api.appstoreconnect.apple.com'+path, method=method, headers=headers, data=body)
        with urlopen(request, timeout=30) as response:
            return json.load(response)

    def read_activity_with_relationships(self, resource_id):
        # asc's activity view omits the API's include option.
        query = urlencode({
            'include': 'achievements,leaderboards',
            'fields[gameCenterActivities]': 'referenceName,vendorIdentifier,minimumPlayersCount,maximumPlayersCount,'
                                            'supportsPartyCode,playStyle,achievements,leaderboards'
        })
        return self.apple_api(f'/v1/gameCenterActivities/{resource_id}?{query}')['data']

    def default_activity_image(self, version_id, path):
        query = ('activities', 'versions', 'default-image', 'view', '--id', version_id)
        result = asc(*query, allow_missing=True)
        remote = result.get('data') or {}
        image_path = ROOT / path
        if not remote.get('id'):
            payload = {'data': {
                'type': 'gameCenterActivityImages',
                'attributes': {'fileName': image_path.name, 'fileSize': image_path.stat().st_size},
                'relationships': {'version': {'data': {'type': 'gameCenterActivityVersions', 'id': version_id}}}
            }}
            remote = self.apple_api('/v1/gameCenterActivityImages', 'POST', payload)['data']
        state = (remote.get('attributes', {}).get('assetDeliveryState') or {}).get('state')
        if state == 'AWAITING_UPLOAD':
            if self.verify_only:
                raise RuntimeError(f'Activity default artwork not uploaded: {path}')
            remote = self.apple_api('/v1/gameCenterActivityImages/'+remote['id'])['data']
            contents = image_path.read_bytes()
            for op in remote['attributes']['uploadOperations']:
                part = contents[op['offset']:op['offset'] + op['length']]
                headers = {h['name']: h['value'] for h in op['requestHeaders']}
                request = Request(op['url'], method=op['method'], data=part, headers=headers)
                with urlopen(request, timeout=30) as response:
                    response.read()
            payload = {'data': {'type': 'gameCenterActivityImages', 'id': remote['id'], 'attributes': {'uploaded': True}}}
            self.apple_api('/v1/gameCenterActivityImages/'+remote['id'], 'PATCH', payload)
            remote = None
        return verify_artwork(query, path, remote, wide=True)

    def image_for(self, group, localization_id, path):
        query = (group, 'localizations', 'image', 'view', '--id', localization_id)
        remote = asc(*query, allow_missing=True).get('data') or {}
        if not remote.get('id'):
            self.mutate(group, 'images', 'upload', '--localization-id', localization_id, '--file', ROOT / path)
        return verify_artwork(query, path, remote, wide=group == 'activities')

    def run(self):
        report = {'appId': APP, 'locale': LOCALE, 'publication': 'STAGED_ONLY',
                  'achievements': [], 'leaderboards': [], 'activities': [], 'relationshipWrites': []}
        achievement_ids = {}
        leaderboard_ids = {}
        if asc('activities', 'releases', 'list', '--app', APP, '--paginate')['data']:
            raise RuntimeError('Unexpected activity release records')

        existing = existing_items('achievements')
        for item in CATALOG['achievements']:
            expected = {'points': item['points'], 'showBeforeEarned': True, 'repeatable': False}
            remote = self.resource('achievements', existing, item, expected, '--points', item['points'])
            resource_id = achievement_ids[item['suffix']] = remote['id']
            versions = staged_versions('achievements', '--achievement-id', resource_id, item['id'])
            loc = self.localization_id('achievements', item, '--achievement-id', resource_id,
                                       beforeEarnedDescription='--before-earned-description',
                                       afterEarnedDescription='--after-earned-description')
            artwork = self.image_for('achievements', loc, item['image'])
            report['achievements'].append({'id': resource_id, 'vendorId': item['id'], 'points': item['points'],
                                           'localizationId': loc, 'image': artwork, 'versions': versions, 'releaseCount': 0})
            print(f"Verified achievement: {item['name']}", flush=True)

        existing = existing_items('leaderboards')
        for item in CATALOG['leaderboards']:
            expected = {'defaultFormatter': item['formatter'], 'scoreSortType': item['sort'],
                        'submissionType': item['submissionType'], 'scoreRangeStart': str(item['scoreRangeStart']),
                        'scoreRangeEnd': str(item['scoreRangeEnd'])}
            remote = self.resource('leaderboards', existing, item, expected,
                                   '--formatter', item['formatter'], '--sort', item['sort'],
                                   '--submission-type', item['submissionType'],
                                   '--score-range-start', item['scoreRangeStart'], '--score-range-end', item['scoreRangeEnd'])
            resource_id = leaderboard_ids[item['suffix']] = remote['id']
            versions = staged_versions('leaderboards', '--leaderboard-id', resource_id, item['id'])
            loc = self.localization_id('leaderboards', item, '--leaderboard-id', resource_id, description='--description',
                                       formatterSuffix='--formatter-suffix', formatterSuffixSingular='--formatter-suffix-singular')
            report['leaderboards'].append({'id': resource_id, 'vendorId': item['id'], 'configuration': remote['attributes'],
                                           'localizationId': loc, 'versions': versions, 'releaseCount': 0})
            print(f"Verified leaderboard: {item['name']}", flush=True)

        default_query = urlencode({'include': 'defaultLeaderboard', 'fields[gameCenterDetails]': 'defaultLeaderboard'})
        detail = self.apple_api(f"/v1/gameCenterDetails/{CATALOG['gameCenterDetailId']}?{default_query}")['data']
        default_board = detail['relationships']['defaultLeaderboard'].get('data') or {}
        matches(default_board, {'id': leaderboard_ids[CATALOG['defaultLeaderboard']]}, 'Default leaderboard')
        report['defaultLeaderboardId'] = default_board['id']

        existing = existing_items('activities')
        for item in CATALOG['activities']:
            # Create the version separately to avoid asc's invalid inline local ID.
            expected = {'minimumPlayersCount': 1, 'maximumPlayersCount': 1, 'playStyle': 'ASYNCHRONOUS'}
            remote = self.resource('activities', existing, item, expected, '--min-players', 1, '--max-players', 1,
                                   '--supports-party-code', 'false', '--play-style', 'ASYNCHRONOUS',
                                   '--create-initial-version', 'false')
            resource_id = remote['id']
            versions = asc('activities', 'versions', 'list', '--activity-id', resource_id)['data']
            if not versions:
                versions = [self.mutate('activities', 'versions', 'create', '--activity-id', resource_id)['data']]
            if len(versions) != 1 or versions[0]['attributes']['state'] != 'PREPARE_FOR_SUBMISSION':
                raise RuntimeError(f"Unexpected activity versions for {item['id']}")
            version = versions[0]
            loc = self.localization_id('activities', item, '--version-id', version['id'], description='--description')
            artwork = self.image_for('activities', loc, item['image'])
            default_artwork = self.default_activity_image(version['id'], item['image'])
            expected = {group: sorted(ids[suffix] for suffix in item[group])
                        for group, ids in [('achievements', achievement_ids), ('leaderboards', leaderboard_ids)]}
            confirmed = self.read_activity_with_relationships(resource_id)
            changed = False
            for group, linked in expected.items():
                existing_ids = sorted(x['id'] for x in confirmed['relationships'][group]['data'])
                if existing_ids == linked or self.verify_only:
                    continue
                self.mutate('activities', group, 'set', '--activity-id', resource_id, '--ids', ','.join(linked))
                report['relationshipWrites'].append({'activityId': resource_id, 'type': group, 'ids': linked, 'result': 'API accepted'})
                changed = True
            if changed:
                confirmed = self.read_activity_with_relationships(resource_id)
            matches(confirmed['attributes'], {'supportsPartyCode': False}, item['id'])
            associations = {group: sorted(x['id'] for x in confirmed['relationships'][group]['data']) for group in expected}
            matches(associations, expected, item['id'] + ' relationships')
            report['activities'].append({
                'id': resource_id, 'vendorId': item['id'], 'configuration': confirmed['attributes'],
                'localizationId': loc, 'image': artwork, 'defaultImage': default_artwork,
                'versions': [{'id': version['id'], **version['attributes']}], 'verifiedRelationships': associations
            })
            print(f"Verified activity: {item['name']}", flush=True)

        report['activityReleaseCount'] = 0
        report['totalAchievementPoints'] = sum(x['points'] for x in CATALOG['achievements'])
        report['verificationLimits'] = [
            'Checks metadata, image delivery, version states, activity associations and absent releases via live API. '
            'Does not prove authenticated device gameplay.'
        ]
        report['verifiedAt'] = datetime.now(timezone.utc).isoformat()
        output = ROOT / ('verification.json' if self.verify_only else 'staging.json')
        output.write_text(json.dumps(report, indent=2)+'\n')
        print(f'Saved {output}. All 20 components remain PREPARE_FOR_SUBMISSION; no releases created.', flush=True)


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--verify-only', action='store_true')
    CatalogStager(verify_only=parser.parse_args().verify_only).run()
