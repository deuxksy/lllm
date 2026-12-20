#!/usr/bin/env python3
# axiom의 MFLUX를 요청마다 실행해 OpenAI 이미지 형태로 PNG를 돌려준다. Python 표준 library만 쓴다.

import argparse
import base64
import json
import os
import random
import shutil
import subprocess
import sys
import tempfile
import time
from dataclasses import dataclass
from datetime import datetime, timedelta, timezone
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from typing import cast

HOST = '127.0.0.1'
DEFAULT_PORT = 18081
DEFAULT_TMPDIR = Path.home() / 'Library' / 'Caches' / 'lllm-image-server' / 'tmp'
EXEC_TIMEOUT = 240.0
WAIT_TIMEOUT = 200.0
QUEUE = 2
MAX_BODY = 64 * 1024
DRAIN_LIMIT = 1024 * 1024
MAX_PROMPT = 4000
MIN_SIDE = 512
MAX_SIDE = 1536
MAX_PIXELS = 1_572_864
PNG_SIGNATURE = bytes([137, 80, 78, 71, 13, 10, 26, 10])
KST = timezone(timedelta(hours=9))
HEALTH_PATH = '/health'
GENERATIONS_PATH = '/v1/images/generations'


class InvalidRequest(Exception):
    def __init__(self, param: str | None):
        super().__init__(param)
        self.param = param


class GenerationFailed(Exception):
    def __init__(self, exit_code: int | None, detail: str | None = None):
        super().__init__(exit_code)
        self.exit_code = exit_code
        self.detail = detail


class ModelNotFound(Exception):
    def __init__(self, model: str):
        super().__init__(model)
        self.model = model


@dataclass(frozen=True)
class Model:
    command: str
    prefix: str
    mflux_args: tuple[str, ...]


MODELS: dict[str, Model] = {
    'flux2-klein-4b': Model(
        command='mflux-generate-flux2',
        prefix='',
        mflux_args=(
            '--model', 'flux2-klein-4b', '--steps', '4', '-q', '4',
            '--mlx-cache-limit-gb', '2', '--compute-precision', 'float16',
        ),
    ),
    'moss-image-nsfw': Model(
        command='mflux-generate-moss-image',
        prefix='moss_xvstyle, ',
        mflux_args=(
            '--model', 'moss-image-sft', '-q', '4',
            '--lora', 'axiomofmind/Moss-image-nsfw-uncensored-lora:pytorch_lora_weights.safetensors', '0.8',
            '--lora', 'lodestones/MOSS-Image-SFT-8-steps-dmd:lora.safetensors', '1.0',
            '--steps', '8', '--guidance', '1', '--mlx-cache-limit-gb', '2',
        ),
    ),
}


def log(**fields) -> None:
    stamp = datetime.now(KST).isoformat(timespec='seconds')
    print(json.dumps({'ts': stamp, **fields}), flush=True)


def error_body(message: str, type_: str, param: str | None = None, code: str | None = None) -> dict:
    return {'error': {'message': message, 'type': type_, 'param': param, 'code': code}}


def parse_size(value: object) -> tuple[int, int]:
    if value is None or value == 'auto':
        return 1024, 1024
    try:
        width_text, height_text = str(value).split('x')
        width, height = int(width_text), int(height_text)
    except ValueError:
        raise InvalidRequest('size') from None
    sides = (width, height)
    if any(side < MIN_SIDE or side > MAX_SIDE or side % 16 for side in sides) or width * height > MAX_PIXELS:
        raise InvalidRequest('size')
    return width, height


INVALID_REQUEST_MESSAGES = {
    None: 'Invalid request body',
    'model': 'model must be a string',
    'prompt': f'prompt must be a non-empty string of at most {MAX_PROMPT} characters',
    'size': f'size must be auto or WxH where each side is a multiple of 16 from {MIN_SIDE} to {MAX_SIDE} and the image is at most {MAX_PIXELS} pixels',
    'n': 'only n = 1 is supported',
    'seed': 'seed must be an integer from 0 to 4294967295',
    'output_format': 'only output_format = png is supported',
    'response_format': 'only response_format = b64_json is supported',
}


@dataclass(frozen=True)
class GenerationRequest:
    model: str
    prompt: str
    width: int
    height: int
    seed: int


def validate_request(body: dict) -> GenerationRequest:
    model = body.get('model')
    if not isinstance(model, str):
        raise InvalidRequest('model')
    if model not in MODELS:
        raise ModelNotFound(model)
    prompt = body.get('prompt')
    if not isinstance(prompt, str) or not prompt.strip() or len(prompt) > MAX_PROMPT:
        raise InvalidRequest('prompt')
    width, height = parse_size(body.get('size'))
    n = body.get('n', 1)
    if isinstance(n, bool) or n != 1:
        raise InvalidRequest('n')
    seed = body.get('seed')
    if seed is None:
        seed = random.SystemRandom().randrange(2 ** 32)
    elif isinstance(seed, bool) or not isinstance(seed, int) or not 0 <= seed < 2 ** 32:
        raise InvalidRequest('seed')
    if body.get('output_format', 'png') != 'png':
        raise InvalidRequest('output_format')
    if body.get('response_format', 'b64_json') != 'b64_json':
        raise InvalidRequest('response_format')
    return GenerationRequest(model, prompt, width, height, seed)


def last_line(data: bytes) -> str | None:
    lines = data.decode('utf-8', 'replace').strip().splitlines()
    return lines[-1] if lines else None


def build_command(model: str, prompt_file: Path, output_file: Path, width: int, height: int, seed: int) -> list[str]:
    command = shutil.which(MODELS[model].command)
    if command is None:
        # shell이 command를 못 찾을 때와 같은 code다.
        raise GenerationFailed(127)
    return [
        command,
        *MODELS[model].mflux_args,
        '--width', str(width),
        '--height', str(height),
        '--seed', str(seed),
        '--prompt-file', str(prompt_file),
        '--output', str(output_file),
        '--no-metadata',
    ]


def is_png(path: Path) -> bool:
    try:
        with path.open('rb') as image:
            return image.read(8) == PNG_SIGNATURE
    except OSError:
        return False


def generate(model: str, prompt: str, width: int, height: int, seed: int, tmpdir: Path, exec_timeout: float) -> bytes:
    with tempfile.TemporaryDirectory(prefix='req-', dir=tmpdir) as work:
        prompt_file = Path(work) / 'prompt.txt'
        output_file = Path(work) / 'image.png'
        # prompt를 argv에 두면 ps로 다른 사용자가 읽는다. 그래서 file로 넘긴다.
        prompt_file.write_text(MODELS[model].prefix + prompt, encoding='utf-8')
        command = build_command(model, prompt_file, output_file, width, height, seed)
        result = subprocess.run(
            command,
            stdin=subprocess.DEVNULL,
            stdout=subprocess.DEVNULL,
            stderr=subprocess.PIPE,
            timeout=exec_timeout,
            env=os.environ | {'HF_HUB_OFFLINE': '1'},
            check=False,
        )
        if result.returncode != 0:
            raise GenerationFailed(result.returncode, last_line(result.stderr))
        # MFLUX가 이미 있는 이름을 피해 다른 이름으로 저장할 수 있어 folder에서 찾는다.
        candidates = [output_file, *sorted(Path(work).glob('*.png'))]
        image = next((path for path in candidates if is_png(path)), None)
        if image is None:
            raise GenerationFailed(None, last_line(result.stderr))
        return image.read_bytes()


class ImageServerHandler(BaseHTTPRequestHandler):
    protocol_version = 'HTTP/1.1'
    server_version = 'lllm-image-server'
    sys_version = ''
    timeout = 30

    def do_GET(self) -> None:
        if self.path.split('?', 1)[0] == HEALTH_PATH:
            self.send_json(200, {'status': 'ok'})
        else:
            self.send_json(404, error_body(f'Unknown request URL: GET {self.path}', 'invalid_request_error'))

    def do_POST(self) -> None:
        path = self.path.split('?', 1)[0]
        if path != GENERATIONS_PATH:
            self.send_json(404, error_body(f'Unknown request URL: POST {self.path}', 'invalid_request_error'))
            return
        started = time.monotonic()
        fields = {'model': None, 'size': None, 'seed': None}
        try:
            body = self.read_json_body()
            if isinstance(body.get('model'), str):
                fields['model'] = body['model']
            request = validate_request(body)
            fields.update(model=request.model, size=f'{request.width}x{request.height}', seed=request.seed)
            server = cast('ImageServer', self.server)
            image = generate(request.model, request.prompt, request.width, request.height, request.seed, server.tmpdir, server.exec_timeout)
            status, payload = 200, {'created': int(time.time()), 'data': [{'b64_json': base64.b64encode(image).decode()}]}
        except InvalidRequest as exc:
            status, payload = 400, error_body(INVALID_REQUEST_MESSAGES[exc.param], 'invalid_request_error', exc.param)
        except ModelNotFound as exc:
            status, payload = 404, error_body(f"The model '{exc.model}' does not exist", 'invalid_request_error', 'model', 'model_not_found')
        except GenerationFailed as exc:
            # stderr에는 prompt가 섞여 나올 수 있어 응답에는 넣지 않고 log에만 남긴다.
            if exc.detail is not None:
                log(event='mflux_stderr', line=exc.detail)
            reason = 'no image' if exc.exit_code is None else f'exit code {exc.exit_code}'
            status, payload = 500, error_body(f'Image generation failed ({reason})', 'server_error')
        log(**fields, elapsed=round(time.monotonic() - started, 3), status=status)
        self.send_json(status, payload)

    def read_json_body(self) -> dict:
        length_text = self.headers.get('Content-Length')
        if length_text is None or not length_text.isdigit():
            self.close_connection = True
            raise InvalidRequest(None)
        length = int(length_text)
        if length > MAX_BODY:
            # 읽지 않은 채 연결을 닫으면 client이 응답 대신 reset을 본다. 그래서 읽어 버린다.
            self.drain(min(length, DRAIN_LIMIT))
            self.close_connection = True
            raise InvalidRequest(None)
        data = self.rfile.read(length)
        if len(data) != length:
            self.close_connection = True
            raise InvalidRequest(None)
        try:
            body = json.loads(data)
        except ValueError:
            raise InvalidRequest(None) from None
        if not isinstance(body, dict):
            raise InvalidRequest(None)
        return body

    def drain(self, remaining: int) -> None:
        while remaining > 0:
            chunk = self.rfile.read(min(remaining, 64 * 1024))
            if not chunk:
                break
            remaining -= len(chunk)

    def send_json(self, status: int, payload: dict) -> None:
        data = json.dumps(payload, separators=(',', ':')).encode()
        self.send_response(status)
        self.send_header('Content-Type', 'application/json')
        self.send_header('Content-Length', str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def log_message(self, _format: str, *_args: object) -> None:
        # 접근 log는 stderr에 요청 path를 적는다. 요청 기록은 stdout의 JSON 한 줄만 남긴다.
        pass


class ImageServer(ThreadingHTTPServer):
    daemon_threads = True
    block_on_close = False

    def __init__(self, address: tuple[str, int], handler: type[BaseHTTPRequestHandler], tmpdir: Path, exec_timeout: float):
        super().__init__(address, handler)
        self.tmpdir = tmpdir
        self.exec_timeout = exec_timeout


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description='MFLUX image server for LiteLLM')
    parser.add_argument('--port', type=int, default=DEFAULT_PORT)
    parser.add_argument('--tmpdir', type=Path, default=DEFAULT_TMPDIR)
    parser.add_argument('--exec-timeout', type=float, default=EXEC_TIMEOUT)
    parser.add_argument('--wait-timeout', type=float, default=WAIT_TIMEOUT)
    parser.add_argument('--queue', type=int, default=QUEUE)
    args = parser.parse_args(argv)
    server = ImageServer((HOST, args.port), ImageServerHandler, args.tmpdir, args.exec_timeout)
    log(event='start', port=server.server_address[1], tmpdir=str(args.tmpdir))
    try:
        server.serve_forever()
    except KeyboardInterrupt:
        pass
    finally:
        server.server_close()
    return 0


if __name__ == '__main__':
    sys.exit(main())
