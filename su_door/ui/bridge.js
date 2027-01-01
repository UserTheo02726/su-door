'use strict';

// 每次只发送一个意图。上一条响应确定下一次编辑的版本，避免并发整表覆盖。
class DoorBridge {
  constructor(send, render) {
    this.send = send;
    this.render = render;
    this.queue = [];
    this.seq = 0;
    this.current = null;
    this.pending = null;
    this.closed = false;
    this.confirming = false;
  }

  get generating() {
    return this.pending?.type === 'generate' || this.queue.some(item => item.type === 'generate');
  }

  submit(intent) {
    if (!this.current || this.closed || this.generating) return;
    if (this.confirming && !['accept', 'dismiss', 'repick'].includes(intent.type)) return;
    if (this.pending?.type === 'repick') return;
    this.queue.push(intent);
    this.flush();
  }

  flush() {
    if (this.closed || this.pending || !this.queue.length) return;
    this.pending = this.queue.shift();
    const request = {
      seq: ++this.seq,
      revision: this.current.state.revision,
      intent: this.pending
    };
    try {
      this.send(JSON.stringify(request));
    } catch (error) {
      this.receive({ ...this.current, seq: this.seq, error: { code: 'host', message: error.message } });
    }
  }

  receive(payload) {
    if (this.closed || payload.seq !== this.seq || (this.current && !this.pending)) return;
    const sent = this.pending;
    this.pending = null;
    this.current = payload;
    this.confirming = Boolean(payload.error?.code.startsWith('confirm_'));
    if (payload.error) {
      // 失败或需要确认时，禁止已排队的生成请求绕过本次决定。
      this.queue = this.confirming ? [] : this.queue.filter(item => item.type !== 'generate');
    }
    this.render(payload, sent);
    this.flush();
  }

  close() {
    this.closed = true;
    this.queue = [];
  }
}

if (typeof module !== 'undefined') module.exports = DoorBridge;
