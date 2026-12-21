"""Checks made through two actual ENet replicas, including page-local inventory."""
import json
import os
import subprocess
import time

from .directory import encode, require
from .districts import KEYS, PAGES, digest, refs


class DistrictCheck:
    def __init__(self, check):
        self.check = check
        self.repairs = {}
        self.scans = []
        self.check.report['districts'] = self.scans
        self.check.report['limitations'].append(
            'scripted group placement, remote warehouse access, SQLite page save separate from outpost M6')

    def source(self, role):
        if role != 'server':
            return self.check.root / 'server-spatial/spatial.sqlite'
        seed = self.check.root / 'districts.json'
        with (self.check.root / 'seed.log').open('w') as log:
            subprocess.run([str(self.check.args.godot), '--headless', '--path', str(self.check.project),
                            '--script', 'res://scripts/runtime/networked_gameplay/spatial_lab/earth_district_seed.gd',
                            '--', str(seed)], cwd=self.check.project, check=True, timeout=90,
                           env=dict(os.environ, BREAKPOINT_RUNTIME_DISABLED='1'),
                           stdout=log, stderr=subprocess.STDOUT, creationflags=subprocess.CREATE_NO_WINDOW)
        self.expected = refs(json.loads(seed.read_bytes()))
        return seed

    def repair(self, page, index, replay=False):
        for n, key in enumerate(KEYS):
            actor = 'ab'[(n + index) % 2]
            params = dict(key=key, page=page, index=index, action='repair')
            operation = f'operation/district/{key}/{page}/{index}'
            reply = self.check.rpc(actor, 'district', params, operation)
            require(reply.get('replay', False) == replay, 'BAD_DISTRICT_REPLAY')
            require((self.expected[key][page] == reply['digest']) == replay, 'BAD_DISTRICT_REVISION')
            self.expected[key][page] = reply['digest']
            self.repairs[f'{key}/{page}/{index}'] = actor
            if replay:
                conflict = self.check.rpc(actor, 'district', dict(params, index=(index+1) % 10), operation,
                                          allowed_error='COMMAND_REPLAY_CONFLICT')
                require(conflict.get('error_code') == 'COMMAND_REPLAY_CONFLICT', 'DISTRICT_CONFLICT_ACCEPTED')
                contested = self.check.rpc('b' if actor == 'a' else 'a', 'district', params, operation+'-other',
                                           allowed_error='ALREADY_REPAIRED')
                require(contested.get('error_code') == 'ALREADY_REPAIRED', 'REPAIR_RACE')

    def scan(self, label, role):
        started = time.monotonic()
        pid = self.check.spatial.workers[role].proc.pid
        clients = {}
        for actor in ('a', 'b'):
            items, buildings, checksums = {}, {}, {}
            for key in KEYS:
                checksums[key] = {}
                for page in PAGES:
                    params = dict(key=key, page=page, action='read')
                    reply = self.check.rpc(actor, 'district', params,
                                           f'operation/district/read/{label}/{actor}/{key}/{page}')
                    require(reply['pid'] == pid and reply['owner'] == role, 'WRONG_DISTRICT_OWNER')
                    checksums[key][page] = reply['digest']
                    # Persist full replicas separately, keep the command trace bounded.
                    stock, structures = reply.pop('items'), reply.pop('buildings')
                    require(not items.keys() & stock.keys() and not buildings.keys() & structures.keys(),
                            'DUPLICATE_DISTRICT_OBJECT')
                    items.update(stock)
                    buildings.update(structures)
            require(checksums == self.expected, 'DISTRICT_BYTES_CHANGED')
            clients[actor] = dict(items=items, buildings=buildings, checksums=checksums)
        require(clients['a'] == clients['b'], 'DISTRICT_CLIENT_DIVERGENCE')
        expected_items, expected_builds = {}, {}
        for key in KEYS:
            for page in PAGES:
                for i in range(10):
                    path = f'{key}/{page}/{i}'
                    repaired = self.repairs.get(path)
                    expected_builds['construct/'+path] = ([2, 'OPERATIONAL', 'INTACT'] if repaired else
                                                         [1, 'DAMAGED', 'DEGRADED'])
                    for j in range(5):
                        expected_items[f'item/{path}/{j}'] = 'WORLD'
                    for j in range(10):
                        expected_items[f'item/{path}/ore{j}'] = repaired if repaired and not j else 'WORLD'
        require(items == expected_items and buildings == expected_builds, 'DISTRICT_CONTENT')
        self.check.save('replicas-' + label + '.json', clients)
        self.scans.append(dict(label=label, clients=sorted(clients), pid=pid, role=role,
                               digest=digest(encode(clients['a'])), items=len(items), buildings=len(buildings),
                               repairs=len(self.repairs), elapsed_s=round(time.monotonic()-started, 3)))
        self.check.save('report.json', self.check.report)

    def finish(self, events):
        losses = [e for e in events if e['event'].endswith('_loss')]
        moves = [e for e in events if e['event'] in ('restart', 'transfer')]
        require(all(e['districts'] == self.handoff for e in losses + moves[:2]), 'DISTRICT_CUT_CHANGED')
        require(all(e['district_fences'] == list(KEYS) and set(e['generations']) == set(KEYS)
                    for e in moves), 'PARTIAL_DISTRICT_FENCE')
        require([s['repairs'] for s in self.scans] == [3, 3, 6, 6], 'MISSING_DISTRICT_SCAN')
        require(self.scans[0]['digest'] == self.scans[1]['digest'] and
                self.scans[2]['digest'] == self.scans[3]['digest'], 'DISTRICT_REPLICA_CHANGED')
        commits = [e for e in events if e['event'] == 'district_commit']
        require([e['role'] for e in commits] == ['A']*3 + ['C']*3 and
                all(e['pid'] == moves[0]['pid'] for e in commits[3:]), 'WRONG_DISTRICT_WRITER')
