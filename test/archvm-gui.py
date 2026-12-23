#!/usr/bin/env python3
"""Drive a disposable ArchVM release desktop through a private QMP socket.

Start tools/archvm-run --display none --qmp "$d/q" "$iso" on the same host.
Use a new PNG name at every step and inspect the screen before continuing.
Coordinates assume the default 1280x800 desktop with a virtio tablet.

    test/archvm-gui.py "$d/q" clock.png
    test/archvm-gui.py "$d/q" menu.png click=40,15
    test/archvm-gui.py "$d/q" editor.png 'text=mousepad' ret wait=2
    test/archvm-gui.py "$d/q" stress.png random=42,30,180,200,600,400 esc

Use random clicks only inside a verified safe rectangle in a disposable VM.
Actions and literal text are logged. Never enter credentials or personal data.
"""
import argparse
import json
from pathlib import Path
import random
import re
import socket
import subprocess
import tempfile
import time


def expand(actions):
    for action in actions:
        if action.startswith('random='):
            seed, count, x0, y0, x1, y1 = map(int, action[7:].split(','))
            if not (1 <= count <= 1000 and 0 <= x0 <= x1 < 1280 and 0 <= y0 <= y1 < 800):
                raise ValueError('invalid count or rectangle')
            rng = random.Random(seed)
            for _ in range(count):
                yield f'rapid={rng.randint(x0, x1)},{rng.randint(y0, y1)},1'
        else:
            yield action


class Monitor:
    def __init__(self, stream):
        self.stream = stream
        if 'QMP' not in json.loads(stream.readline()):
            raise RuntimeError('expected a QMP greeting')
        self.call('qmp_capabilities')

    def call(self, cmd, **args):
        self.stream.write((json.dumps(dict(execute=cmd, arguments=args)) + '\n').encode())
        self.stream.flush()
        while True:
            line = self.stream.readline()
            if not line:
                raise EOFError(f'QEMU disconnected during {cmd}')
            msg = json.loads(line)
            if 'error' in msg:
                raise RuntimeError(msg['error'])
            if 'return' in msg:
                return msg['return']

    def key(self, key):
        if not re.fullmatch(r'[a-z0-9_]+(-[a-z0-9_]+)*', key):
            raise ValueError(f'invalid key chord {key!r}')
        keys = [dict(type='qcode', data=k) for k in key.split('-')]
        self.call('send-key', keys=keys, **{'hold-time': 55})
        time.sleep(.12)

    def action(self, action):
        op, sep, arg = action.partition('=')
        if not sep:
            self.key(op)
        elif op == 'text':
            names = {' ': 'spc', '-': 'minus', '/': 'slash', '.': 'dot', '_': 'shift-minus',
                     '=': 'equal', ':': 'shift-semicolon', ',': 'comma'}
            for c in arg:
                self.key(names.get(c, 'shift-' + c.lower() if c.isupper() else c))
        elif op == 'wait':
            time.sleep(float(arg))
        elif op in ('click', 'right', 'rapid', 'move'):
            x, y, *counts = map(int, arg.split(','))
            count = counts[0] if counts else 1
            if len(counts) > 1 or not (0 <= x < 1280 and 0 <= y < 800 and 1 <= count <= 1000):
                raise ValueError('invalid click count or position')
            self.call('input-send-event', events=[
                dict(type='abs', data=dict(axis=k, value=int(v*32767/m)))
                for k, v, m in [('x', x, 1280), ('y', y, 800)]])
            if op == 'move':
                return
            button = 'right' if op == 'right' else 'left'
            time.sleep(.25 if op == 'click' else .04)
            for _ in range(count):
                for down in (True, False):
                    self.call('input-send-event', events=[
                        dict(type='btn', data=dict(button=button, down=down))])
                    time.sleep(.15 if op == 'click' else .04)
        else:
            raise ValueError(f'unknown action {op}')

    def capture(self, target):
        with tempfile.TemporaryDirectory(dir=target.parent.resolve()) as tmp:
            ppm = Path(tmp) / 'screen.ppm'
            self.call('screendump', filename=str(ppm))
            png = subprocess.check_output(['pnmtopng', str(ppm)])
            with target.open('xb') as out:
                out.write(png)


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument('socket')
    parser.add_argument('png', type=Path)
    parser.add_argument('actions', nargs='*', help='click=x,y right=x,y move=x,y rapid=x,y,n random=seed,n,x0,y0,x1,y1 wait=s text=abc ctrl-l ret')
    args = parser.parse_args()
    steps = list(expand(args.actions))
    if args.png.exists():
        parser.error('output exists, choose a fresh name')
    with socket.socket(socket.AF_UNIX) as sock:
        sock.settimeout(15)
        sock.connect(args.socket)
        with sock.makefile('rwb') as stream:
            vm = Monitor(stream)
            with args.png.with_suffix('.json').open('x') as log:
                json.dump(dict(request=args.actions, steps=steps), log, indent=2)
                log.write('\n')
            for action in steps:
                vm.action(action)
            time.sleep(.7)
            vm.capture(args.png)


if __name__ == '__main__':
    main()
