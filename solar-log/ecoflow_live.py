#!/usr/bin/env python3
"""Тримає MQTT-підписку на станції акаунта, щоб хмара EcoFlow мала живі дані.

🔑 DELTA 2 без слухача шле показники в хмару раз на 14–103 хв (виміряно 26.12.2026), і quota/all весь цей час
«успішно» віддає старий знімок. Поки є підписник, станція шле зміни щокілька секунд, і quota/all збігається з ними.
Тому досить слухати: журнал, HomeKit і застосунок на Mac далі читають звичайний REST. Лише читання, команд не шле.

  ecoflow_live.py              слухати постійно (сервіс)
  ecoflow_live.py --selftest
"""
import json
import select
import socket
import ssl
import struct
import sys
import time

import ecoflow_client as ef

CLIENT_ID = "efbar-live"     # сталий: EcoFlow обмежує кількість різних ідентифікаторів на добу
KEEPALIVE_S = 60
SILENT_S = 300               # онлайн-станція мовчить стільки = підписуємось наново
SESSION_S = 3600             # щогодини нова сесія: свіжий список станцій


def text(s: str) -> bytes:
    b = s.encode()
    return struct.pack("!H", len(b)) + b


def varlen(n: int) -> bytes:
    out = b""
    while True:
        n, b = n >> 7, n & 127
        out += bytes([b | (128 if n else 0)])
        if not n:
            return out


def packet(kind: int, body: bytes = b"") -> bytes:
    return bytes([kind]) + varlen(len(body)) + body


def read_exact(sock, n: int) -> bytes:
    out = b""
    while len(out) < n:
        chunk = sock.recv(n - len(out))
        if not chunk:
            raise ConnectionError("з'єднання закрито")
        out += chunk
    return out


def read_packet(sock) -> tuple[int, bytes]:
    kind, n, shift = read_exact(sock, 1)[0], 0, 0
    while True:
        b = read_exact(sock, 1)[0]
        n |= (b & 127) << shift
        shift += 7
        if not b & 128:
            return kind, read_exact(sock, n)
        if shift > 21:
            raise ConnectionError("зіпсута довжина пакета")


def topic(body: bytes) -> str:
    n = struct.unpack("!H", body[:2])[0]
    return body[2:2 + n].decode()


def session() -> None:
    """Одна сесія: підключитись, підписатись, слухати. Вихід = час підключатись наново."""
    cfg = ef.load_config()
    devs = ef.device_list(cfg)
    cert = ef.call("/iot-open/sign/certification", cfg=cfg)["data"]
    acc, host = cert["certificateAccount"], cert["url"]
    raw = socket.create_connection((host, int(cert["port"])), 15)
    with ssl.create_default_context().wrap_socket(raw, server_hostname=host) as s:
        s.sendall(packet(0x10, text("MQTT") + bytes([4, 0xC2]) + struct.pack("!H", KEEPALIVE_S)
                         + text(CLIENT_ID) + text(acc) + text(cert["certificatePassword"])))
        kind, body = read_packet(s)
        if kind != 0x20 or body[1] != 0:
            raise ConnectionError(f"брокер відмовив: {body[1:].hex()}")
        s.sendall(packet(0x82, struct.pack("!H", 1) + b"".join(text(f"/open/{acc}/{d['sn']}/quota") + b"\0" for d in devs)))
        kind, body = read_packet(s)
        if kind != 0x90 or 0x80 in body[2:]:
            raise ConnectionError("брокер відхилив підписку")
        online = [d for d in devs if str(d.get("online")) == "1"]
        print(f"слухаю станцій: {len(devs)}, онлайн: {len(online)}", flush=True)
        start = pinged = time.monotonic()
        heard = {d["sn"]: start for d in online}
        while time.monotonic() - start < SESSION_S:
            if s.pending() or select.select([s], [], [], 5)[0]:
                kind, body = read_packet(s)
                if kind >> 4 == 3:
                    heard[topic(body).split("/")[3]] = time.monotonic()
            now = time.monotonic()
            if now - pinged > KEEPALIVE_S / 2:
                s.sendall(packet(0xC0))
                pinged = now
            if any(now - heard[d["sn"]] > SILENT_S for d in online):
                print("онлайн-станція мовчить, підписуюсь наново", flush=True)
                return


def main() -> None:
    import requests
    pause = 5
    while True:
        t0 = time.monotonic()
        try:
            session()
            pause = 5
        except (ef.EcoflowError, requests.RequestException, OSError, KeyError, ValueError) as e:
            pause = 5 if time.monotonic() - t0 > 60 else min(300, pause * 2)
            print(f"обрив ({type(e).__name__}: {e}), наступна спроба за {pause} с", flush=True)
        time.sleep(pause)


def selftest() -> None:
    class Fake:
        def __init__(self, b): self.b = b
        def recv(self, n):                       # по байту: пакет може прийти шматками
            out, self.b = self.b[:1], self.b[1:]
            return out
    for n in (0, 5, 127, 128, 20000):
        assert read_packet(Fake(packet(0x30, b"x" * n))) == (0x30, b"x" * n), n
    assert topic(text("/open/acc/SN/quota") + b"{}").split("/")[3] == "SN"
    try:
        read_packet(Fake(b"\x30\x05ab"))
        raise AssertionError("обрив посеред пакета не помічено")
    except ConnectionError:
        pass
    print("selftest ok")


if __name__ == "__main__":
    selftest() if sys.argv[1:] == ["--selftest"] else main()
