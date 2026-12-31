"""A program that draws on its console, run in the real editor on Windows.

    python tools/lane/console.py [path of phosphoride.exe] [folder for the pictures]

Until 2026-12-31 the Output pane showed the bytes of a drawing, and not the drawing. This
runs one with F9 and reads the pane back by the clipboard: a program that draws, one that
never ends a line, and one that only prints. PHOSPHOR_HOST says which phosphor. Exit 0 when
each pane had what it should.

In a window station of its own, as fieldkeys.py explains: nothing appears on the screen of
the person, and neither their keys nor their clipboard are touched.

With a folder it takes pictures instead, which is where colours are looked at, and checks
nothing. Windows draws nothing in such a station, so that one is a desktop beside the one
of the person: not seen either, but with the same clipboard, and so it is not used.
"""
import ctypes as C
import os
import struct
import subprocess
import sys
import tempfile
import time
import zlib
from ctypes import wintypes as W

from fieldkeys import (ALL, CTRL, ENUM, K, U, clip, cls, must, press, start, text)

G = C.WinDLL('gdi32')
for f, res, args in (
        (U.GetDC, W.HANDLE, [W.HWND]), (U.ReleaseDC, C.c_int, [W.HWND, W.HANDLE]),
        (U.GetProcessWindowStation, W.HANDLE, []), (U.PrintWindow, W.BOOL, [W.HWND, W.HANDLE, W.UINT]),
        (U.GetWindowLongW, W.LONG, [W.HWND, C.c_int]), (U.GetParent, W.HWND, [W.HWND]),
        (U.EnumChildWindows, W.BOOL, [W.HWND, ENUM, W.LPARAM]),
        (G.CreateCompatibleDC, W.HANDLE, [W.HANDLE]),
        (G.CreateCompatibleBitmap, W.HANDLE, [W.HANDLE, C.c_int, C.c_int]),
        (G.SelectObject, W.HANDLE, [W.HANDLE, W.HANDLE]), (G.DeleteObject, W.BOOL, [W.HANDLE]),
        (G.DeleteDC, W.BOOL, [W.HANDLE]),
        (G.GetDIBits, C.c_int, [W.HANDLE, W.HANDLE, W.UINT, W.UINT, C.c_void_p, C.c_void_p, W.UINT])):
    f.restype, f.argtypes = res, args

DRAWS = '''ok% = crt_init()
print cls$(); hidecursor$();
print at$(1, 3); bold$(); color$(14); "TITLE"; reset$();
for c% = 0 to 15
  print at$(3 + c%, 3); color$(c%); "###"; reset$(); " color "; str$(c%);
  print at$(3 + c%, 20); color$(15, c% mod 8); " back "; reset$();
next
print at$(3, 30); underline$(); "underline"; reset$();
print at$(4, 30); inverse$(); " inverse "; reset$();
print at$(5, 30); faint$(); "faint"; reset$();
print at$(6, 30); italic$(); "italic"; reset$();
print at$(20, 3); "done."; showcursor$();
println
'''
# It never ends a line, so nothing of it would be seen before its end; and it is stopped.
LIVES = '''print cls$();
n% = 0
while 1 = 1
  n% = n% + 1
  print at$(1, 1); "frame"; at$(2, 1); str$(n%);
  x = pause(0.02)
end while
'''
PLAIN = '''println "only text"
'''


def shown(h, form):
    """IsWindowVisible answers no to all of them, because the desktop itself is not seen."""
    while h and h != form:
        if not U.GetWindowLongW(h, -16) & 0x10000000:   # GWL_STYLE, WS_VISIBLE
            return False
        h = U.GetParent(h)
    return True


def picture(hwnd, path):
    r = W.RECT()
    U.GetWindowRect(hwnd, C.byref(r))
    w, h = r.right - r.left, r.bottom - r.top
    screen = U.GetDC(None)
    dc, bmp = G.CreateCompatibleDC(screen), G.CreateCompatibleBitmap(screen, w, h)
    was = G.SelectObject(dc, bmp)
    U.PrintWindow(hwnd, dc, 2)
    G.SelectObject(dc, was)
    head = (C.c_ubyte * 40)()
    C.memmove(head, C.byref((C.c_int32 * 3)(40, w, -h)), 12)
    head[12], head[14] = 1, 32
    bits = (C.c_ubyte * (w * h * 4))()
    G.GetDIBits(dc, bmp, 0, h, bits, head, 0)
    data = bytearray(w * h * 3)
    data[0::3], data[1::3], data[2::3] = bits[2::4], bits[1::4], bits[0::4]
    rows = b''.join(b'\0' + data[y * w * 3:(y + 1) * w * 3] for y in range(h))

    def part(kind, body):
        return struct.pack('>I', len(body)) + kind + body + struct.pack('>I', zlib.crc32(kind + body))
    with open(path, 'wb') as f:
        f.write(b'\x89PNG\r\n\x1a\n' + part(b'IHDR', struct.pack('>IIBBBBB', w, h, 8, 2, 0, 0, 0)) +
                part(b'IDAT', zlib.compress(rows)) + part(b'IEND', b''))
    G.DeleteObject(bmp)
    G.DeleteDC(dc)
    U.ReleaseDC(None, screen)


def main():
    here = os.path.dirname(os.path.abspath(__file__))
    exe = os.path.abspath(sys.argv[1] if len(sys.argv) > 1 else
                          os.path.join(here, '..', '..', 'bin', 'phosphoride.exe'))
    pictures = os.path.abspath(sys.argv[2]) if len(sys.argv) > 2 else None
    if pictures:
        station = must('GetProcessWindowStation', U.GetProcessWindowStation())
    else:
        station = must('CreateWindowStation', U.CreateWindowStationW(None, 0, ALL, None))
        must('SetProcessWindowStation', U.SetProcessWindowStation(station))
    name = C.create_unicode_buffer(256)
    must('the name of the station', U.GetUserObjectInformationW(station, 2, name, 512, None))
    lane = 'lane%d' % os.getpid()
    desk = must('CreateDesktop', U.CreateDesktopW(lane, None, None, 0, ALL, None))
    must('SetThreadDesktop', U.SetThreadDesktop(desk))
    bad = 0

    def check(what, ok, got=''):
        nonlocal bad
        bad += not ok
        print('%s  %s%s' % ('ok  ' if ok else 'FAIL', what, '' if ok else ': %r' % (got,)))

    def run(label, source, look, seconds, then):
        folder = tempfile.mkdtemp(prefix='phosphor-console-')
        with open(os.path.join(folder, 'draws.bas'), 'w', newline='\n') as f:
            f.write(source)
        ini = os.path.join(folder, 'settings.ini')
        with open(ini, 'w') as f:
            f.write('[window]\ntheme=%s\n' % look)
        os.environ['PHOSPHORIDE_CONFIG'] = ini
        child = start(subprocess.list2cmdline([exe, os.path.join(folder, 'draws.bas')]),
                      name.value + '\\' + lane)
        try:
            form = None
            for _ in range(100):
                time.sleep(0.2)
                found = []

                def top(h, _):
                    p = W.DWORD()
                    U.GetWindowThreadProcessId(h, C.byref(p))
                    if p.value == child.pid and 'draws.bas' in text(h):
                        found.append(h)
                    return True
                U.EnumWindows(ENUM(top), 0)
                if found:
                    form = found[0]
                    break
            if not form:
                sys.exit('no window of the editor')
            time.sleep(1.5)
            thread = U.GetWindowThreadProcessId(form, None)
            must('AttachThreadInput', U.AttachThreadInput(K.GetCurrentThreadId(), thread, True))
            syn = must('the focus of the editor', U.GetFocus())
            press(0x78)     # F9
            time.sleep(seconds)

            # The pane of the drawing is the other control of the class of the text.
            others, memo = [], []

            def each(h, _):
                if shown(h, form):
                    if h != syn and cls(h) == cls(syn) and U.GetParent(h) != form:
                        others.append(h)
                    if '> run draws.bas' in text(h):
                        memo.append(h)
                return True
            U.EnumChildWindows(form, ENUM(each), 0)

            def drawn():
                """What Select All and Copy take from whichever of them is the console."""
                for h in others:
                    clip('nothing')
                    U.SetFocus(h)
                    press(ord('A'), CTRL)
                    press(ord('C'), CTRL)
                    if '> run draws.bas' in clip():
                        return clip().replace('\r\n', '\n').split('\n')
                return []
            if not pictures:
                then(drawn, memo)
            else:
                picture(form, os.path.join(pictures, '%s-%s.png' % (label, look)))
            press(0x71, CTRL)     # Ctrl+F2 stops what still runs
            time.sleep(0.5)
        finally:
            K.TerminateProcess(child.process, 1)
            K.WaitForSingleObject(child.process, 5000)
            U.AttachThreadInput(K.GetCurrentThreadId(), thread, False)
            for f in os.listdir(folder):
                os.remove(os.path.join(folder, f))
            os.rmdir(folder)

    def still(drawn, memo):
        lines = drawn()
        check('the drawing is in the pane', len(lines) >= 21, lines)
        check('no sequence is', lines and not any('\x1b' in s or '[0m' in s for s in lines), lines)
        check('the title is at its column', '  TITLE' in lines, lines)
        check('two things of one row are in it',
              any(s.startswith('  ### color 0') and s.endswith('underline') for s in lines), lines)
        check('the end of the run is under it',
              [s for s in lines if s][-2:] == ['  done.', '> finished (0)'], lines)
        check('the plain pane is not there', not memo, memo)

    def moving(drawn, memo):
        one = drawn()
        two = drawn()
        check('a line without end is seen while it runs', 'frame' in one, one)
        check('and it moves', one != two, two)

    def plain(drawn, memo):
        check('plain text stays in the plain pane', len(memo) == 1 and 'only text' in text(memo[0]))

    for look in ('dark', 'light'):
        run('draws', DRAWS, look, 2.5, still)
    run('lives', LIVES, 'dark', 2.0, moving)
    run('plain', PLAIN, 'dark', 2.0, plain)
    if pictures:
        print('pictures in ' + pictures)
        return 0
    print('%d failed' % bad)
    return 1 if bad else 0


if __name__ == '__main__':
    sys.exit(main())
