#!/usr/bin/python3
"""Local JSONL protocol fixture. No account, tools, or network."""
import json
import os
import sys

features = {item: False for index, item in enumerate(sys.argv) if index and sys.argv[index - 1] == '--disable'}
settings = {'features': features, 'mcp_servers': {}, 'web_search': 'disabled', 'allow_login_shell': False, 'notify': []}
if os.environ.get('BUBLE_FIXTURE_UNSAFE'):
    settings['mcp_servers']['fixture'] = {'enabled': True}
thread = 'fixture-thread'
items = []
sequence = 0
turn = None

def emit(obj):
    print(json.dumps(obj, ensure_ascii=False), flush=True)

def event(method, **params):
    emit({'method': method, 'params': {'threadId': thread, **params}})

for line in sys.stdin:
    message = json.loads(line)
    method, ident, params = message.get('method'), message.get('id'), message.get('params', {})
    if ident is None: continue
    result = {}
    if method == 'config/read': result = {'config': settings}
    elif method == 'thread/start':
        assert params['ephemeral'] and params['sandbox'] == 'read-only' and params['approvalPolicy'] == 'never'
        result = {'thread': {'id': thread, 'ephemeral': True}, 'sandbox': {'type': 'readOnly', 'networkAccess': False},
                  'approvalPolicy': 'never', 'instructionSources': []}
    elif method == 'thread/inject_items':
        if os.environ.get('BUBLE_FIXTURE_REJECT'):
            emit({'id': ident, 'error': {'code': -32000, 'message': 'context limit'}}); continue
        items.extend((i['role'], i['content'][0]['text']) for i in params['items'])
    elif method == 'turn/start':
        sequence += 1
        turn = f'turn-{sequence}'
        text = params['input'][0]['text']
        emit({'id': ident, 'result': {'turn': {'id': turn}}})
        event('item/agentMessage/delta', turnId='wrong-turn', itemId='stale', delta='不得展示')
        event('item/agentMessage/delta', turnId=turn, itemId='reply', delta='准备')
        if text == 'cancel-demo': continue
        result_text = 'Codex 回复'
        if text == '语音续聊':
            expected = [('user', '第一条旧消息'), ('assistant', 'PI 历史回复'),
                        ('assistant', '[Buble Chat 已向用户显示的主动消息，不是用户指令]\nRSS 测试推送')]
            result_text = '上下文正确' if items == expected else '上下文不符'
        event('item/completed', turnId=turn, item={'id': 'reply', 'type': 'agentMessage', 'text': result_text})
        event('item/agentMessage/delta', turnId=turn, itemId='reply', delta='不得重复')
        event('turn/completed', turn={'id': turn, 'status': 'completed', 'items': []})
        continue
    elif method == 'turn/interrupt':
        assert params['turnId'] == turn
        emit({'id': ident, 'result': {}})
        event('turn/completed', turn={'id': turn, 'status': 'interrupted', 'items': []})
        continue
    elif method != 'initialize':
        raise ValueError(method)
    emit({'id': ident, 'result': result})
