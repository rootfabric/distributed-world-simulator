"""Visual checks and manual play use the same Earth role / profile arguments."""
import time

from tools.live2.visual_seam_check import VisualCheck, require
from tools.spatial_lab.earth import Earth, OUTPOST


class EarthVisual(VisualCheck):
    def __init__(self, args):
        super().__init__(args)
        if not args.play:
            for group in ("animation_library", "base_characters"):
                require((self.project/'assets/external/quaternius'/group).is_dir(),
                        'QUATERNIUS_ASSETS_REQUIRED ' + group)
        self.spatial = Earth(args.godot, self.root/'spatial', args.items, args.steps, fast=True)
        self.spatial.load_on_presence = args.play

    def prepare_stop(self):
        self.spatial.expect_disconnect.set()

    def spawn(self, role):
        if role == 'server':
            self.server_env = self.spatial.start()
        super().spawn(role)
        if role == 'server':
            self.spatial.bind(self.processes[role])

    def idle(self, phase):
        if phase == 'idle':
            self.spatial.demand.set()
            self.wait('outpost-active', lambda: OUTPOST in self.spatial.patch, 30)
            proc = self.spatial.workers['C'].proc
            proc.kill()
            proc.wait(timeout=5)
            self.wait('outpost-recovered', lambda: any(e['event'] == 'recovered' and e['old_pid'] == proc.pid
                                                      for e in self.spatial.events), 10)
        super().idle(phase)
        if phase == 'stopped':
            self.spatial.demand.clear()
            self.wait('outpost-returned', lambda: not self.spatial.patch, 30)
            require(self.spatial.moves['b/B'] and self.spatial.moves['b/C'], 'NO_DISTRIBUTED_MOVEMENT')

    def run(self):
        try:
            if self.args.play:
                return self.play()
            return super().run()
        finally:
            if self.spatial.thread.ident is not None:
                try:
                    self.spatial.close()
                except Exception as exc:
                    self.report.update(result='FAIL', spatial_error=str(exc))
                    raise
                finally:
                    self.report['spatial'] = dict(events=self.spatial.events, moves=dict(self.spatial.moves))
                    self.save('report.json', self.report)

    def play(self):
        # No automation endpoints or automatic fault injection during manual play.
        require(not self.args.expected_head or self.head == self.args.expected_head, 'EXPECTED_HEAD_MISMATCH')
        try:
            self.spawn('server')
            self.wait('server-ready', lambda: '"event":"node_ready"' in (self.root/'server/runtime.log').read_text(errors='replace'))
            for actor in ('a', 'b'):
                self.spawn(actor)
            print('Earth Playtest', self.root, flush=True)
            while any(self.processes[r].poll() is None for r in ('a', 'b')):
                require(self.processes['server'].poll() is None and self.spatial.thread.is_alive(), 'SERVER_EXIT')
                time.sleep(.5)
            require(all(self.processes[r].returncode == 0 for r in ('a','b')), 'CLIENT_EXIT')
            self.report['result'] = 'STOPPED'
            return 0
        finally:
            self.prepare_stop()
            for proc in self.processes.values():
                if proc.poll() is None:
                    proc.terminate()
                    proc.wait(10)
            for log in self.logs:
                log.close()
