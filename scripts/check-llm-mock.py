"""Disposable loopback mock server verifying OpenAI-compatible, Anthropic LLM extraction end-to-end."""
import http.server
import json
import subprocess
import sys
import threading


class MockLLMHandler(http.server.BaseHTTPRequestHandler):
    def log_message(self, format, *args):
        pass

    def _send_json(self, code, payload):
        body = json.dumps(payload, ensure_ascii=False).encode("utf-8")
        self.send_response(code)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def do_POST(self):
        length = int(self.headers.get("Content-Length", "0"))
        payload = json.loads(self.rfile.read(length).decode("utf-8"))

        if self.path == "/v1/chat/completions":
            assert self.headers.get("Authorization") == "Bearer mock-key"
            # Simulate a gateway rejecting response_format so retry-without-json-mode is verified.
            if "response_format" in payload:
                self._send_json(400, {"error": {"message": "response_format unsupported"}})
                return
            user_msg = payload["messages"][-1]["content"]
            if user_msg.strip() == "Ping":
                self._send_json(200, {"choices": [{"message": {"content": "OK"}}]})
                return
            result = {
                "summary": "课题中期汇报会通知",
                "items": [
                    {
                        "title": "上午 9:30 课题中期汇报会（302 会议室）",
                        "date": "2026-12-08",
                        "time_hint": "09:30 · 302 会议室",
                        "board": "research",
                        "suggested_topic": "课题中期汇报",
                        "topic_reason": "属于核心阶段性交付",
                        "prep_steps": ["准备 15 分钟汇报 PPT", "打印 6 份阶段成果摘要"],
                    },
                    {
                        "title": "向会议联系人确认参会名单",
                        "date": "2026-12-07",
                        "time_hint": "",
                        "board": "daily",
                        "suggested_topic": "Other",
                        "topic_reason": "会前联络事务",
                        "prep_steps": ["邮件回复参会确认"],
                    },
                ],
            }
            self._send_json(200, {"choices": [{"message": {"content": json.dumps(result, ensure_ascii=False)}}]})
            return

        if self.path == "/v1/messages":
            assert self.headers.get("x-api-key") == "mock-anthropic-key"
            assert self.headers.get("anthropic-version") == "2023-06-01"
            user_msg = payload["messages"][-1]["content"]
            if user_msg.strip() == "Ping":
                self._send_json(200, {"content": [{"type": "text", "text": "OK"}]})
                return
            result = {
                "summary": "Anthropic extraction",
                "items": [
                    {
                        "title": "提交中期汇报材料",
                        "date": "2026-12-08",
                        "time_hint": "09:30",
                        "board": "daily",
                        "suggested_topic": "Other",
                        "topic_reason": "日常提交",
                        "prep_steps": ["核对终稿页码"],
                    }
                ],
            }
            self._send_json(200, {"content": [{"type": "text", "text": json.dumps(result, ensure_ascii=False)}]})
            return

        self._send_json(404, {"error": {"message": "unknown path"}})


def main():
    binary = sys.argv[1]
    server = http.server.ThreadingHTTPServer(("127.0.0.1", 0), MockLLMHandler)
    port = server.server_address[1]
    thread = threading.Thread(target=server.serve_forever, daemon=True)
    thread.start()
    try:
        proc = subprocess.run([binary, "--check-llm", f"http://127.0.0.1:{port}"], check=False)
        sys.exit(proc.returncode)
    finally:
        server.shutdown()
        server.server_close()


if __name__ == "__main__":
    main()
