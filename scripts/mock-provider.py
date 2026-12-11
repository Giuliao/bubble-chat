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
        tool_demo = 'pi-tool-approval-demo' in prompt and request['messages'][-1]['role'] == 'user'
        slow = 'cancel-demo' in prompt
        if request['messages'][-1]['role'] == 'tool' and request['messages'][-1].get('tool_call_id') == 'fixture_read':
            chunks = ('Pi 已读取', '测试文件') if 'safe test fixture' in prompt else ('Pi 未读取', '测试文件')
        elif '接着聊：以下 JSON' in prompt:
            content = request['messages'][-1]['content']
            if isinstance(content, list):
                content = ''.join(block.get('text', '') for block in content)
            data = json.loads(content.split('\n', 1)[1])
            if data == {'quote': '我还挺喜欢那种只解释“为什么”的代码注释。你喜欢哪种注释？', 'reply': '为什么偏爱这种？'}:
                chunks = ('我更喜欢解释缘由的，', '过几个月回来看还知道自己为什么这么写。')
            else:
                chunks = ('引用', '不匹配')
        elif '你为用户整理 RSS 增量' in prompt:
            body = json.dumps({'overview': 'RSS 测试概要', 'highlights': [{'article': 1, 'reason': '内容来自订阅源。' * 20}]}, ensure_ascii=False, indent=2)
            chunks = (body[:70], body[70:])
        elif '验证跨后端上下文' in prompt:
            rows = [m for m in request['messages'][:-1] if 'Codex 留下这句' in str(m) or 'Codex 回复' in str(m)]
            valid = len(rows) == 2 and rows[0]['role'] == 'user' and rows[1]['role'] == 'assistant'
            chunks = ('角色和', '顺序正确') if valid else ('角色和', '顺序不符')
        elif '语音接RSS-demo' in prompt:
            prior = str(request['messages'][:-1])
            chunks = ('接着聊，', '这是 RSS 的第一条。') if 'RSS 测试概要' in prior and '你为用户整理 RSS 增量' not in prior else ('未找到', 'RSS 上下文。')
        elif '语音接天气-demo' in prompt:
            prior = request['messages'][:-1]
            pushes = [m for m in prior if '测试提醒：预计降温十度。' in str(m)]
            isolated = '日志专用秘密-demo' not in str(prior)
            chunks = ('看到提醒，', '建议带外套。') if len(pushes) == 1 and isolated else ('缺少提醒，', '无法接话。')
        elif '可用的具体线索' in prompt:
            chunks = ('从别的窗口转到浏览器，', '是要查东西，还是单纯换个脑子？') if 'quality-reject-demo' in prompt else ('我还挺喜欢那种只解释“为什么”的代码注释。', '你喜欢哪种注释？')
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
            if tool_demo:
                assert any(t.get('function', {}).get('name') == 'read' for t in request.get('tools', []))
                event({'role': 'assistant', 'tool_calls': [{'index': 0, 'id': 'fixture_read', 'type': 'function',
                       'function': {'name': 'read', 'arguments': '{"path":"approval-fixture.txt"}'}}]})
                event({}, 'tool_calls'); self.wfile.write(b'data: [DONE]\n\n'); self.wfile.flush()
                return
            event({'role': 'assistant', 'content': chunks[0]})
            time.sleep(4 if slow else 0.25)
            event({'content': chunks[1]})
            event({}, 'stop'); self.wfile.write(b'data: [DONE]\n\n'); self.wfile.flush()
        except (BrokenPipeError, ConnectionResetError):
            pass


server = ThreadingHTTPServer(('127.0.0.1', 0), Model)
Path(sys.argv[1]).write_text(str(server.server_port))
server.serve_forever()
