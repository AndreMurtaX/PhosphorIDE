#!/usr/bin/env python3
"""A model that is not one: it answers what this file says, as Ollama would.

    ./fake-model.py [port]

THE ASSISTANT DRIVEN WITHOUT A KEY, A COST OR A NETWORK. The editor speaks to Ollama at
127.0.0.1:11434 without a key, so a small server there is a whole service to it, and what
the panel does with an answer may be tried on a screen nobody watches. Every request gets
the next answer of TURNS, and the last one again after the end.
"""
import json
import sys
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer


def say(words):
    return {'type': 'text', 'text': words}


def use(name, **given):
    return {'type': 'tool_use', 'name': name, 'input': given}


TURNS = [
    # The first request: it writes, is told of an error, corrects, and says so.
    [say('I will add a **greeting** in a file of its own.'),
     use('write_file', path='lib/greet.bas', text="function greet$(name$)\n  greet$ = \"Hello, \" + name$\nend function\n"),
     use('edit_file', path='assistant.bas', old_text='println "one"',
         new_text='include "lib/greet.bas"\nprintln greet$("Ana"')],
    [use('check_program')],
    [use('edit_file', path='assistant.bas', old_text='greet$("Ana"', new_text='greet$("Ana")')],
    [say('The program greets Ana now. The greeting is in `lib/greet.bas`:\n```\nprintln greet$("Ana")\n```')],
    # The second: it asks for a file that is not of the program.
    [use('read_file', path='notes.txt')],
    [say('I read what you allowed, or went on without it.')],
    # The third: slow, for Stop.
    'slow',
    [say('Here I am again.')],
]
# A request with the words "with no name", from a program that was never saved.
UNNAMED = [
    [use('write_file', path='program.bas', text='include "lib/hi.bas"\nprintln hi$()\n'),
     use('write_file', path='lib/hi.bas', text='function hi$()\n  hi$ = "Hi"\nend function\n')],
    [say('It says hi.')],
]
TURN = [0]
OTHER = [0]


class Handler(BaseHTTPRequestHandler):
    def log_message(self, *args):
        pass

    def reply(self, kind, body):
        self.send_response(200)
        self.send_header('Content-Type', kind)
        self.send_header('Content-Length', str(len(body)))
        self.send_header('Connection', 'close')
        self.end_headers()
        self.wfile.write(body)

    def do_GET(self):
        self.reply('application/json', json.dumps({'models': [{'name': 'pretend:1b'}]}).encode())

    def do_POST(self):
        asked = self.rfile.read(int(self.headers.get('Content-Length', 0)))
        if self.path.startswith('/api/show'):
            self.reply('application/json', json.dumps({'capabilities': ['tools', 'vision']}).encode())
            return
        if b'with no name' in asked:
            turn = UNNAMED[min(OTHER[0], len(UNNAMED) - 1)]
            OTHER[0] += 1
        else:
            turn = TURNS[min(TURN[0], len(TURNS) - 1)]
        TURN[0] += 1
        print('turn', TURN[0], flush=True)
        if turn == 'slow':
            time.sleep(20)
            turn = [say('Too late.')]
        else:
            time.sleep(0.4)
        out = [('message_start', {'message': {'usage': {'input_tokens': 900, 'output_tokens': 1}}})]
        uses = False
        for i, block in enumerate(turn):
            if block['type'] == 'text':
                out.append(('content_block_start', {'index': i, 'content_block': {'type': 'text', 'text': ''}}))
                out.append(('content_block_delta', {'index': i, 'delta': {'type': 'text_delta', 'text': block['text']}}))
            else:
                uses = True
                out.append(('content_block_start', {'index': i, 'content_block': {
                    'type': 'tool_use', 'id': 'u%d_%d' % (TURN[0], i), 'name': block['name'], 'input': {}}}))
                out.append(('content_block_delta', {'index': i, 'delta': {
                    'type': 'input_json_delta', 'partial_json': json.dumps(block['input'])}}))
            out.append(('content_block_stop', {'index': i}))
        out.append(('message_delta', {'delta': {'stop_reason': 'tool_use' if uses else 'end_turn'},
                                      'usage': {'output_tokens': 60}}))
        out.append(('message_stop', {}))
        body = ''.join('event: %s\ndata: %s\n\n' % (k, json.dumps(dict(v, type=k))) for k, v in out)
        try:
            self.reply('text/event-stream', body.encode())
        except OSError:
            pass            # it was stopped


if __name__ == '__main__':
    port = int(sys.argv[1]) if len(sys.argv) > 1 else 11434
    ThreadingHTTPServer(('127.0.0.1', port), Handler).serve_forever()
