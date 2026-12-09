"""Loopback-only OpenAI-compatible SSE fixture. No upstream network or credentials."""
import json
import sys
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path


class Model(BaseHTTPRequestHandler):
    def log_message(self, *args):
        pass

    def do_POST(self):
        request = json.loads(self.rfile.read(int(self.headers['Content-Length'])))
        if '503-demo' in str(request['messages'][-1]):
            data = json.dumps({'error': {'message': 'model service is unavailable (503)', 'type': 'service_unavailable'}}).encode()
            self.send_response(503); self.send_header('Content-Type', 'application/json'); self.send_header('Content-Length', str(len(data))); self.end_headers(); self.wfile.write(data); return
        prompt = str(request['messages'][-1])
        slow = 'cancel-demo' in prompt
        if '可用的具体线索' in prompt:
            chunks = ('从别的窗口转到浏览器，', '是要查东西，还是单纯换个脑子？') if 'quality-reject-demo' in prompt else ('刚才那一段很像括号：', '合上以后，原句还能接着读。')
        else:
            chunks = ('气泡', '就绪')
        self.send_response(200)
        self.send_header('Content-Type', 'text/event-stream')
        self.end_headers()
        def event(delta, finish=None):
            entry = dict(id='local-test', object='chat.completion.chunk', created=1, model='test',
                         choices=[dict(index=0, delta=delta, finish_reason=finish)])
            self.wfile.write(('data: ' + json.dumps(entry) + '\n\n').encode()); self.wfile.flush()
        try:
            event({'role': 'assistant', 'content': chunks[0]})
            time.sleep(4 if slow else 0.25)
            event({'content': chunks[1]})
            event({}, 'stop'); self.wfile.write(b'data: [DONE]\n\n'); self.wfile.flush()
        except (BrokenPipeError, ConnectionResetError):
            pass


server = ThreadingHTTPServer(('127.0.0.1', 0), Model)
Path(sys.argv[1]).write_text(str(server.server_port))
server.serve_forever()
