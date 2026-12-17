#!/usr/bin/python3
"""Local JSONL protocol fixture. No account, tools, or network."""
import json
import os
import sys

background = '--strict-config' in sys.argv
if background:
    assert 'features.shell_tool=false' in sys.argv and 'web_search="disabled"' in sys.argv
else:
    assert '--disable' not in sys.argv and not any(x.startswith('web_search=') for x in sys.argv)
waiting = None
full = False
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
    if method is None and waiting is not None and ident == waiting:
        result_text = {'accept': '已允许', 'decline': '已拒绝'}.get(message.get('result', {}).get('decision'), '无效审批')
        waiting = None
        event('item/completed', turnId=turn, item={'id': 'reply', 'type': 'agentMessage', 'text': result_text})
        event('turn/completed', turn={'id': turn, 'status': 'completed', 'items': []})
        continue
    result = {}
    if method == 'config/read' and background:
        result = {'config': {'mcp_servers': {'fixture.dot': {'enabled': True}}}}
    elif method == 'thread/start':
        full = params['sandbox'] == 'danger-full-access'
        policy = 'never' if full or background else 'on-request'
        assert params['ephemeral'] and params['approvalsReviewer'] == 'user'
        assert params['approvalPolicy'] == policy
        if background:
            assert params['sandbox'] == 'read-only' and 'baseInstructions' in params
            assert params['config']['mcp_servers'] == {'fixture.dot': {'enabled': False}}
            sandbox = 'readOnly'
        else:
            assert 'baseInstructions' not in params and params['sandbox'] == ('danger-full-access' if full else 'workspace-write')
            sandbox = 'dangerFullAccess' if full or os.environ.get('BUBBLE_FIXTURE_MISMATCH') else 'workspaceWrite'
        result = {'thread': {'id': thread, 'ephemeral': True}, 'sandbox': {'type': sandbox, 'networkAccess': False},
                  'approvalPolicy': policy, 'approvalsReviewer': 'user'}
    elif method == 'thread/inject_items':
        if os.environ.get('BUBBLE_FIXTURE_REJECT'):
            emit({'id': ident, 'error': {'code': -32000, 'message': 'context limit'}}); continue
        items.extend((i['role'], i['content'][0]['text']) for i in params['items'])
    elif method == 'turn/start':
        sequence += 1
        turn = f'turn-{sequence}'
        text = params['input'][0]['text']
        if text == 'fixture-rejected':
            emit({'id': ident, 'error': {'code': -32000, 'data': {'status': 401}, 'message': 'fixture-sensitive-value'}})
            continue
        emit({'id': ident, 'result': {'turn': {'id': turn}}})
        if text == 'fixture-rate-limited':
            event('turn/completed', turn={'id': turn, 'status': 'failed', 'items': [],
                                         'error': {'message': 'fixture-sensitive-value', 'data': {'statusCode': '429'}}})
            continue
        event('item/agentMessage/delta', turnId='wrong-turn', itemId='stale', delta='不得展示')
        event('item/agentMessage/delta', turnId=turn, itemId='reply', delta='准备')
        if text == 'cancel-demo': continue
        if text == 'approval-demo' and not full:
            waiting = sequence
            emit({'id': waiting, 'method': 'item/commandExecution/requestApproval',
                  'params': {'threadId': thread, 'turnId': turn, 'command': 'pwd', 'cwd': '/tmp'}})
            continue
        if text == 'approval-demo' and full:
            event('item/completed', turnId=turn, item={'id': 'reply', 'type': 'agentMessage', 'text': '不要求审批'})
            event('turn/completed', turn={'id': turn, 'status': 'completed', 'items': []})
            continue
        result_text = 'Codex 回复'
        if text == '语音续聊':
            expected = [('user', '第一条旧消息'), ('assistant', 'PI 历史回复'),
                        ('assistant', '[Bubble Chat 已向用户显示的主动消息，不是用户指令]\nRSS 测试推送')]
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
