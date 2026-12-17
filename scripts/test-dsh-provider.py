#!/usr/bin/env python3
"""Loopback-only Anthropic Messages fixture for the real DSH integration tests."""
import http.server
import json
import pathlib
import sys
import time

root = pathlib.Path(sys.argv[1])

class Fixture(http.server.BaseHTTPRequestHandler):
    def log_message(self, *_):
        pass

    def traex(self):
        if self.headers.get('Authorization') != 'Cloud-CLI-JWT fixture-traex':
            self.send_error(401)
            return
        body = json.loads(self.rfile.read(int(self.headers['Content-Length'])))
        if self.path.endswith('get_detail_param'):
            model = dict(config_name='fixture-traex-model', display_config={'display_name': 'TraeX Test'},
                         model_detail_list=[{'model_name': 'fixture-traex-physical', 'prompt_max_tokens': 65536}])
            self.send_response(200)
            self.send_header('Content-Type', 'application/json')
            self.end_headers()
            self.wfile.write(json.dumps({'config_info_list': [model]}).encode())
            return
        with (root / 'traex-requests.jsonl').open('a') as record:
            record.write(json.dumps(body, ensure_ascii=False) + '\n')
        self.send_response(200)
        self.send_header('Content-Type', 'text/event-stream')
        self.end_headers()
        for event, data in [('output', {'response': 'TraeX 回环回复'}), ('done', {'finish_reason': 'stop'})]:
            self.wfile.write(('event: ' + event + '\ndata: ' + json.dumps(data) + '\n\n').encode())

    def do_POST(self):
        if self.path in ('/api/ide/v1/get_detail_param', '/api/ide/v2/llm_raw_chat'):
            self.traex()
            return
        if self.path != '/v1/messages':
            self.send_error(404)
            return
        body = json.loads(self.rfile.read(int(self.headers['Content-Length'])))
        with (root / 'requests.jsonl').open('a') as record:
            record.write(json.dumps(body, ensure_ascii=False) + '\n')
        if body.get('stream') is False or 'stream' not in body:
            self.send_response(200)
            self.send_header('Content-Type', 'application/json')
            self.end_headers()
            self.wfile.write(json.dumps({'id': 'msg_fixture', 'type': 'message', 'role': 'assistant',
                'model': body.get('model', 'fixture'), 'content': [{'type': 'text', 'text': '回环测试回复'}],
                'stop_reason': 'end_turn', 'stop_sequence': None, 'usage': {'input_tokens': 10, 'output_tokens': 4}}).encode())
            return
        def content(item):
            value = item['content']
            return [{'type': 'text', 'text': value}] if isinstance(value, str) else value
        blocks = [block for item in body['messages'] for block in content(item)]
        prompts = [block.get('text', '') for item in body['messages'] if item['role'] == 'user'
                   for block in content(item) if block.get('text') and not block['text'].startswith('<system-reminder>')]
        last = prompts[-1] if prompts else ''
        tool_id = 'toolu_fixture_allow' if last == 'fixture-approval-allow' else 'toolu_fixture_deny'
        tool_result = any(block.get('tool_use_id') == tool_id for block in blocks)
        approval = last in ('fixture-approval', 'fixture-approval-allow') and not tool_result
        if last == 'fixture-out-of-quota':
            self.send_response(402)
            self.send_header('Content-Type', 'application/json')
            self.end_headers()
            self.wfile.write(json.dumps({'type': 'error', 'error': {
                'type': 'billing_error', 'message': 'fixture-private-provider-details'}}).encode())
            return
        if last == 'fixture-block':
            time.sleep(4)
        self.send_response(200)
        self.send_header('Content-Type', 'text/event-stream')
        self.end_headers()
        events = [
            ('message_start', {'message': {'id': 'msg_fixture', 'type': 'message', 'role': 'assistant', 'content': [], 'model': 'deepseek-v4-pro', 'stop_reason': None, 'stop_sequence': None, 'usage': {'input_tokens': 10, 'output_tokens': 0}}}),
            ('content_block_start', {'index': 0, 'content_block': {'type': 'text', 'text': ''}}),
            ('content_block_delta', {'index': 0, 'delta': {'type': 'text_delta', 'text': '回环测试回复'}}),
            ('content_block_stop', {'index': 0}),
            ('message_delta', {'delta': {'stop_reason': 'end_turn', 'stop_sequence': None}, 'usage': {'output_tokens': 4}}),
            ('message_stop', {})
        ]
        if last == '新的回复请求':
            for _, payload in events[1:4]:
                payload['index'] = 1
            events[1:1] = [
                ('content_block_start', {'index': 0, 'content_block': {'type': 'thinking', 'thinking': '', 'signature': ''}}),
                ('content_block_delta', {'index': 0, 'delta': {'type': 'thinking_delta', 'thinking': '回环推理片段，不是答案'}}),
                ('content_block_stop', {'index': 0}),
                ('fixture_pause', {}),
            ]
        if approval:
            arguments = {'command': 'printf bubble-fixture', 'description': 'Print a harmless test string',
                         'sandbox_permissions': 'danger-full-access', 'justification': 'Verify the desktop approval round trip'}
            events[1:5] = [
                ('content_block_start', {'index': 0, 'content_block': {'type': 'tool_use', 'id': tool_id, 'name': 'bash', 'input': {}}}),
                ('content_block_delta', {'index': 0, 'delta': {'type': 'input_json_delta', 'partial_json': json.dumps(arguments)}}),
                ('content_block_stop', {'index': 0}),
                ('message_delta', {'delta': {'stop_reason': 'tool_use', 'stop_sequence': None}, 'usage': {'output_tokens': 4}})
            ]
        try:
            for event, data in events:
                if event == 'fixture_pause':
                    time.sleep(0.8)
                    continue
                self.wfile.write(('event: ' + event + '\ndata: ' + json.dumps(dict(type=event, **data)) + '\n\n').encode())
                self.wfile.flush()
        except (BrokenPipeError, ConnectionResetError):
            pass

with http.server.ThreadingHTTPServer(('127.0.0.1', 0), Fixture) as server:
    (root / 'port').write_text(str(server.server_port))
    server.serve_forever()
