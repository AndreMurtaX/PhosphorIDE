"""Which control the editing keys reach, asked of the real editor on Windows.

    python tools/lane/fieldkeys.py [path of phosphoride.exe]

On 2026-12-31 Ctrl+V pasted in the program whatever had the keyboard, and only the
right-click menu of a field could paste there: the menu bar takes a key before the
control that has the focus. This presses the keys in Find in Files and in the text,
and reads back where the words went. Exit 0 when each went where the caret was.

IT RUNS IN A WINDOW STATION OF ITS OWN. Nothing appears on the screen of the person,
no key of theirs can reach it, and the clipboard is another one, because a clipboard
belongs to a station. SendKeys cannot work there, so the keys are posted, and the state
of Ctrl is set through an attached input queue.
"""
import ctypes as C
import os
import subprocess
import sys
import tempfile
import time
from ctypes import wintypes as W

U = C.WinDLL('user32', use_last_error=True)
K = C.WinDLL('kernel32', use_last_error=True)
ALL = 0x10000000
WM_GETTEXT, WM_SETTEXT, WM_KEYDOWN, WM_KEYUP = 0x0D, 0x0C, 0x100, 0x101
CTRL, SHIFT = 0x11, 0x10

for f, res, args in (
        (U.CreateWindowStationW, W.HANDLE, [W.LPCWSTR, W.DWORD, W.DWORD, C.c_void_p]),
        (U.SetProcessWindowStation, W.BOOL, [W.HANDLE]),
        (U.CreateDesktopW, W.HANDLE, [W.LPCWSTR, C.c_void_p, C.c_void_p, W.DWORD, W.DWORD, C.c_void_p]),
        (U.SetThreadDesktop, W.BOOL, [W.HANDLE]),
        (U.PostMessageW, W.BOOL, [W.HWND, W.UINT, W.WPARAM, W.LPARAM]),
        (U.SendMessageTimeoutW, C.c_ssize_t,
         [W.HWND, W.UINT, W.WPARAM, C.c_void_p, W.UINT, W.UINT, C.c_void_p]),
        (U.GetFocus, W.HWND, []), (U.SetFocus, W.HWND, [W.HWND]),
        (U.GetWindowThreadProcessId, W.DWORD, [W.HWND, C.c_void_p]),
        (U.GetClassNameW, C.c_int, [W.HWND, W.LPWSTR, C.c_int]),
        (U.OpenClipboard, W.BOOL, [W.HWND]), (U.GetClipboardData, W.HANDLE, [W.UINT]),
        (U.SetClipboardData, W.HANDLE, [W.UINT, W.HANDLE]),
        (U.GetUserObjectInformationW, W.BOOL, [W.HANDLE, C.c_int, C.c_void_p, W.DWORD, C.c_void_p]),
        (K.CreateProcessW, W.BOOL, [W.LPCWSTR, W.LPWSTR, C.c_void_p, C.c_void_p, W.BOOL, W.DWORD,
                                    C.c_void_p, W.LPCWSTR, C.c_void_p, C.c_void_p]),
        (K.TerminateProcess, W.BOOL, [W.HANDLE, W.UINT]),
        (K.WaitForSingleObject, W.DWORD, [W.HANDLE, W.DWORD]),
        (K.GlobalAlloc, W.HANDLE, [W.UINT, C.c_size_t]),
        (K.GlobalLock, C.c_void_p, [W.HANDLE]), (K.GlobalUnlock, W.BOOL, [W.HANDLE])):
    f.restype, f.argtypes = res, args
ENUM = C.WINFUNCTYPE(W.BOOL, W.HWND, W.LPARAM)
U.EnumWindows.argtypes = [ENUM, W.LPARAM]


def must(what, value):
    if not value:
        sys.exit('%s failed: %d' % (what, C.get_last_error()))
    return value


def text(h):
    b = C.create_unicode_buffer(4096)
    U.SendMessageTimeoutW(h, WM_GETTEXT, 4096, b, 2, 5000, None)
    return b.value


def cls(h):
    b = C.create_unicode_buffer(256)
    U.GetClassNameW(h, b, 256)
    return b.value


def clip(new=None):
    for _ in range(50):
        if U.OpenClipboard(None):
            break
        time.sleep(0.05)
    else:
        sys.exit('the clipboard of the station does not open')
    try:
        if new is None:
            h = U.GetClipboardData(13)
            if not h:
                return ''
            s = C.wstring_at(K.GlobalLock(h))
            K.GlobalUnlock(h)
            return s
        U.EmptyClipboard()
        data = C.create_unicode_buffer(new)
        h = K.GlobalAlloc(2, C.sizeof(data))
        C.memmove(K.GlobalLock(h), data, C.sizeof(data))
        K.GlobalUnlock(h)
        must('SetClipboardData', U.SetClipboardData(13, h))
    finally:
        U.CloseClipboard()


def press(vk, *mods):
    """The key goes to whatever has the focus, as the keyboard would send it."""
    keys = (C.c_ubyte * 256)()
    for m in mods:
        keys[m] = 0x80
    U.SetKeyboardState(keys)
    scan = U.MapVirtualKeyW(vk, 0) << 16
    h = must('GetFocus', U.GetFocus())
    U.PostMessageW(h, WM_KEYDOWN, vk, 1 | scan)
    time.sleep(0.25)
    U.PostMessageW(h, WM_KEYUP, vk, 0xC0000001 | scan)
    time.sleep(0.25)
    U.SetKeyboardState((C.c_ubyte * 256)())
    time.sleep(0.1)


class Startup(C.Structure):
    _fields_ = [('cb', W.DWORD), ('r1', W.LPWSTR), ('desktop', W.LPWSTR), ('title', W.LPWSTR)] + \
        [(n, W.DWORD) for n in ('x', 'y', 'w', 'h', 'cw', 'ch', 'fill', 'flags')] + \
        [('show', W.WORD), ('r2', W.WORD), ('r3', C.c_void_p),
         ('i', W.HANDLE), ('o', W.HANDLE), ('e', W.HANDLE)]


class Started(C.Structure):
    _fields_ = [('process', W.HANDLE), ('thread', W.HANDLE), ('pid', W.DWORD), ('tid', W.DWORD)]


def start(line, desktop):
    """subprocess has no lpDesktop, and without one the child opens on the screen of the
    person: the desktop has to be named."""
    si, pi = Startup(), Started()
    si.cb, si.desktop = C.sizeof(si), desktop
    must('CreateProcess', K.CreateProcessW(None, C.create_unicode_buffer(line), None, None,
                                           False, 0, None, None, C.byref(si), C.byref(pi)))
    return pi


def main():
    here = os.path.dirname(os.path.abspath(__file__))
    exe = os.path.abspath(sys.argv[1] if len(sys.argv) > 1 else
                          os.path.join(here, '..', '..', 'bin', 'phosphoride.exe'))
    # Before any window: a thread with one cannot move. NO NAME, because only an
    # administrator may give one; Windows then names it after the logon session.
    station = must('CreateWindowStation', U.CreateWindowStationW(None, 0, ALL, None))
    must('SetProcessWindowStation', U.SetProcessWindowStation(station))
    name = C.create_unicode_buffer(256)
    must('the name of the station', U.GetUserObjectInformationW(station, 2, name, 512, None))
    lane = 'lane%d' % os.getpid()
    desk = must('CreateDesktop', U.CreateDesktopW(lane, None, None, 0, ALL, None))
    must('SetThreadDesktop', U.SetThreadDesktop(desk))

    folder = tempfile.mkdtemp(prefix='phosphor-fieldkeys-')
    program = os.path.join(folder, 'keys.bas')
    with open(program, 'w', newline='\n') as f:
        f.write("println 1\n")
    os.environ['PHOSPHORIDE_CONFIG'] = os.path.join(folder, 'settings.ini')
    child = start(subprocess.list2cmdline([exe, program]), name.value + '\\' + lane)
    bad = 0

    def check(what, got, want):
        nonlocal bad
        ok = got == want
        bad += not ok
        print('%s  %s: %r%s' % ('ok  ' if ok else 'FAIL', what, got,
                               '' if ok else ', it should be %r' % want))

    try:
        form = None
        for _ in range(100):
            time.sleep(0.2)
            found = []

            def top(h, _):
                p = W.DWORD()
                U.GetWindowThreadProcessId(h, C.byref(p))
                if p.value == child.pid and 'keys.bas' in text(h):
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
        # The text has the focus from the start, and its class says only 'Window'.
        syn = must('the focus of the editor', U.GetFocus())

        def program_text():
            """All of the text, by the clipboard: SynEdit does not answer WM_GETTEXT."""
            U.SetFocus(syn)
            press(ord('A'), CTRL)
            press(ord('C'), CTRL)
            return clip().replace('\r\n', '\n')

        before = program_text()
        check('the program is read', before, 'println 1')

        press(ord('F'), CTRL, SHIFT)
        time.sleep(0.5)
        field = U.GetFocus()
        check('Find in Files has the keyboard', cls(field), 'Edit')
        U.SendMessageTimeoutW(field, WM_SETTEXT, 0, C.create_unicode_buffer(''), 2, 5000, None)

        clip('from the clipboard')
        press(ord('V'), CTRL)
        check('Ctrl+V in the field', text(field), 'from the clipboard')
        check('the program after it', program_text(), before)
        U.SetFocus(field)

        clip('something else')
        U.SendMessageTimeoutW(field, 0xB1, 0, 4, 2, 5000, None)   # EM_SETSEL
        press(ord('C'), CTRL)
        check('Ctrl+C in the field', clip(), 'from')
        press(ord('X'), CTRL)
        check('Ctrl+X in the field', text(field), ' the clipboard')
        press(ord('Z'), CTRL)
        check('Ctrl+Z in the field', text(field), 'from the clipboard')
        check('the program was not touched', program_text(), before)

        # And the other way: with the caret in the text, the text takes them.
        clip("' pasted\n")
        press(ord('V'), CTRL)
        check('Ctrl+V in the text', program_text(), "' pasted\n")
        press(ord('Z'), CTRL)
        check('Ctrl+Z in the text', program_text(), before)
        press(ord('Y'), CTRL)
        check('Ctrl+Y in the text', program_text(), "' pasted\n")
        check('the field was not touched', text(field), 'from the clipboard')
    finally:
        K.TerminateProcess(child.process, 1)
        K.WaitForSingleObject(child.process, 5000)
        for f in os.listdir(folder):
            os.remove(os.path.join(folder, f))
        os.rmdir(folder)
    print('%d failed' % bad)
    return 1 if bad else 0


if __name__ == '__main__':
    sys.exit(main())
