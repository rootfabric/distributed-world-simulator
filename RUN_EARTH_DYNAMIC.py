"""Run Earth Playtest with optional local spatial workers, or verify the full ENet path."""
import argparse
import json
from pathlib import Path

from RUN_SPATIAL_LAB import engine_path
from tools.live2.shared_gameplay_check import SharedGameplayCheck, require, durable
from copy import deepcopy
from tools.spatial_lab.district_check import DistrictCheck
from tools.spatial_lab.earth import Earth, OUTPOST


class DynamicCheck(SharedGameplayCheck):
    def __init__(self, args):
        super().__init__(args)
        self.servers = []
        self.report['limitations'] = ['local Godot workers and two headless Earth ENet clients',
                                      'fault targets worker C only; M3 subsequently restarts gracefully']

        self.districts = DistrictCheck(self) if args.districts else None

    def server_environment(self, role):
        self.spatial = Earth(self.args.godot, self.root / (role + '-spatial'),
                             self.args.items, self.args.steps, fast=True,
                             district_source=self.districts.source(role) if self.districts else None)
        self.servers.append(self.spatial)
        return self.spatial.start()

    def spawn(self, role):
        super().spawn(role)
        if role.startswith('server'):
            self.spatial.bind(self.processes[role])

    def wait(self, name, predicate, *args, **kwargs):
        def checked():
            if self.servers:
                require(not self.spatial.error, self.spatial.error)
                require(self.spatial.thread.is_alive() or name == 'server-stopped', 'SPATIAL_EXIT')
            return predicate()
        return super().wait(name, checked, *args, **kwargs)

    def checkpoint(self, label, *args, **kwargs):
        states = super().checkpoint(label, *args, **kwargs)
        spatial = self.spatial

        def both_on(role, pid):
            return all(spatial.last_route.get(a, (None, None))[:2] == (role, pid) for a in ('a','b'))

        if label == 'before-foundation':
            self.sessions = {r: states[r]['report']['transport_session_id'] for r in states}
            self.wait('players-on-A', lambda: both_on('A', spatial.workers['A'].proc.pid))
            if self.args.fault == 'handoff':
                return states
            spatial.demand.set()
            self.wait('split-by-load', lambda: OUTPOST in spatial.patch and
                      both_on('C', spatial.workers['C'].proc.pid), timeout=24)
            self.validate_sessions(super().checkpoint('on-C', 5, 0, 3, 0, durable(states['a'])))
        elif label == 'foundation' and self.args.fault == 'active':
            self.validate_sessions(states)
            self.wait('foundation-on-C', lambda: spatial.view == {
                'items': states['a']['items']['checksum'],
                'construction': states['a']['construction']['checksum']})
            self.foundation_view = dict(spatial.view)
            proc = spatial.workers['C'].proc
            require(proc.poll() is None and both_on('C', proc.pid), 'C_NOT_ACTIVE')
            # Kill only the exact child launched by this check, with both clients connected.
            proc.kill()
            proc.wait(timeout=5)
            self.wait('recovered-C', lambda: any(e['event'] == 'recovered' and e['old_pid'] == proc.pid
                      for e in spatial.events) and both_on('C', spatial.workers['C'].proc.pid))
            self.validate_sessions(super().checkpoint('after-crash', 5, 0, 1, 1, durable(states['a'])))
        elif label.startswith('after-seam'):
            self.validate_sessions(states)
            if label == 'after-seam-b':
                for player in ('a', 'b'):
                    for role in ('A', 'B', 'C'):
                        require(spatial.moves[player+'/'+role] > 0, 'MISSING_MOVEMENT_'+role)
                spatial.demand.clear()
                self.wait('merge-after-cooling', lambda: 'C' not in spatial.workers and
                          both_on('A', spatial.workers['A'].proc.pid), timeout=24)
                self.validate_sessions(super().checkpoint('returned', *args, **kwargs))
                if self.districts:
                    self.districts.scan('merged', 'A')
        elif label == 'recovered' and self.districts:
            self.districts.repair('7', 9, replay=True)
            self.districts.scan('restarted', 'A')
        return states

    def after_foundation(self, built):
        if self.args.fault == 'active':
            return super().after_foundation(built)
        spatial = self.spatial
        crate = 'container/shared/crate/1'
        item = next(i['item_id'] for i in built['b']['items']['items'] if
                    i['definition_id'] == 'item/ore' and i['location'].get('player_id') == 'b')
        self.item('b', 'container.open', container_id=crate)
        transfer = dict(item_id=item, quantity=-1, target_slot_index=-1, target_item_id='')
        self.item('b', 'item.transfer', target_container_id=crate, **transfer)
        stored = self.checkpoint('transfer-ready', 5, 0, 0, 1)
        self.validate_sessions(stored)
        self.foundation_view = dict(items=stored['a']['items']['checksum'],
                                    construction=stored['a']['construction']['checksum'])
        self.wait('foundation-on-A', lambda: spatial.view == self.foundation_view)
        if self.districts:
            self.districts.repair('0', 0)
            self.districts.scan('prepared', 'A')
            self.districts.handoff = deepcopy(self.districts.expected)
        spatial.faults = {'before', 'after'}
        spatial.demand.set()
        self.wait('recovered-after-handoff', lambda: not spatial.faults and OUTPOST in spatial.patch
                  and all(spatial.last_route[a][:2] == ('C', spatial.workers['C'].proc.pid)
                          for a in ('a', 'b')), timeout=30)
        self.validate_sessions(self.checkpoint('handoff-recovered', 5, 0, 0, 1, durable(stored['a'])))
        if self.districts:
            self.districts.repair('0', 0, replay=True)
            self.districts.scan('recovered', 'C')
            self.districts.repair('7', 9)
        # This must work without reopening the container on the new owner.
        self.item('b', 'item.transfer', target_container_id='inventory/b', **transfer)
        self.item('b', 'container.close', container_id=crate)
        self.rpc('a', 'mine', {'quantity': 3}, 'operation/shared-gameplay/mine-first')
        self.validate_sessions(self.checkpoint('replay-on-C', 5, 0, 1, 1))
        walls = self.walls()
        self.validate_sessions(walls)
        return walls, 1, 2

    def validate_sessions(self, states):
        for r, session in self.sessions.items():
            require(states[r]['report']['transport_session_id'] == session, 'SESSION_CHANGED_' + r)

    def prepare_stop(self):
        for spatial in self.servers:
            spatial.expect_disconnect.set()

    def finish_servers(self):
        failures = []
        for s in self.servers:
            try:
                s.close()
            except Exception as exc:
                failures.append(str(exc))
        self.report['latency'] = {}
        for server in ('server', 'server-recovered'):
            path = self.root / server / 'runtime.log'
            if path.is_file():
                self.report['latency'][server] = [
                    json.loads(line.split(' ', 1)[1])['details']
                    for line in path.read_text(encoding='utf8', errors='replace').splitlines()
                    if line.startswith('[m7_server] {') and '"event":"OUTPOST_TIMING"' in line
                ]
        self.report['spatial'] = [dict(events=s.events, frames=s.tick, movements=dict(s.moves))
                                   for s in self.servers]
        for log in self.root.glob('*spatial/*.log'):
            errors = [line for line in log.read_text(encoding='utf8', errors='replace').splitlines()
                      if 'ERROR:' in line or 'SCRIPT ERROR' in line]
            if errors:
                failures.append(str(log) + ' ' + errors[0])
        require(not failures, str(failures))
        if self.report['result'] == 'PASS':
            events = self.servers[0].events
            if self.districts:
                self.districts.finish(events)
            restart = next(e for e in events if e['event'] == 'restart')
            require(restart['players'] == ['a','b'] and restart['view'] == self.foundation_view,
                    'INCOMPLETE_RECOVERED_VIEW')
            require([e['event'] for e in events if e['event'] in ('transfer', 'restart')]
                    == (['restart', 'transfer', 'transfer'] if self.args.fault == 'handoff' else
                        ['transfer', 'restart', 'transfer']), 'INCOMPLETE_LIFECYCLE')
            if self.args.fault == 'handoff':
                losses = [e for e in events if e['event'].endswith('_loss')]
                require([e['owner'] for e in losses] == ['A', 'C']
                        and len({e['pid'] for e in losses + [restart]}) == 3
                        and all(e['digest'] == restart['digest'] and e['summary'] == restart['summary']
                                for e in losses), 'HANDOFF_CUT_CHANGED')
                summary = restart['summary']
                require(summary['players'] == 2 and summary['items'] > 0 and summary['open'] == 1
                        and summary['building_events'] > 0 and summary['item_checksum'] == self.foundation_view['items']
                        and summary['construction_checksum'] == self.foundation_view['construction'],
                        'HANDOFF_CONTENT')
                require(any(e['event'] == 'outpost_replay' and e['pid'] == restart['pid']
                            and e['operation'] == 'operation/shared-gameplay/mine-first'
                            for e in events), 'MISSING_OWNER_REPLAY')
                commits = [e for e in events if e['event'] == 'outpost_commit' and e['success']]
                require([e['role'] for e in commits if e['kind'] == 'build'] == ['A', 'C']
                        and {e['kind'] for e in commits if e['pid'] == restart['pid']} == {'item', 'mine', 'build'}
                        and any(e['event'] == 'outpost_commit' and e['role'] == 'A' and e['kind'] == 'build'
                                and e['success'] for e in self.servers[1].events), 'MISSING_OWNER_COMMANDS')


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--project', type=Path, default=Path(__file__).resolve().parent)
    parser.add_argument('--godot', type=Path, default=Path('C:/Godot/godot/bin/godot.windows.editor.double.x86_64.exe'))
    parser.add_argument('--output', type=Path, default=Path('C:/distributed-world-simulator/artifacts/playtest-dynamic'))
    parser.add_argument('--expected-head')
    parser.add_argument('--restart-after-seconds', type=int, default=110)
    parser.add_argument('--items', type=int, default=6000)
    parser.add_argument('--fault', choices=['active', 'handoff'], default='active')
    parser.add_argument('--districts', action='store_true', help='Move three populated districts as a group')
    parser.add_argument('--steps', type=int, default=52)
    mode = parser.add_mutually_exclusive_group()
    mode.add_argument('--visual', action='store_true', help='Test recovery and handoff with two GUI game clients')
    mode.add_argument('--play', action='store_true', help='Manual play with two clients, no forced crashes')
    args = parser.parse_args()
    args.godot = Path(engine_path(str(args.godot)))
    require(args.restart_after_seconds >= 60, 'RESTART_WINDOW_TOO_SHORT')
    if args.districts:
        require(args.fault == 'handoff', 'DISTRICTS_REQUIRE_HANDOFF')
    if args.visual or args.play:
        require(args.fault == 'active', 'HANDOFF_REQUIRES_HEADLESS_CHECK')
        from tools.live2.earth_visual import EarthVisual
        return EarthVisual(args).run()
    return DynamicCheck(args).run()


if __name__ == '__main__':
    raise SystemExit(main())
