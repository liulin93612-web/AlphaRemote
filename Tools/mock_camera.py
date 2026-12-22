#!/usr/bin/env python3
"""
mock_camera.py — 模拟 Sony 相机的 PTP/IP 服务器，用于 AlphaRemote 协议层自测。

模拟内容：
  - PTP/IP 握手（Init_Command / Init_Event）
  - OpenSession / CloseSession
  - Sony SDIO_Connect(1/2/3)、SDIO_GetExtDeviceInfo(0x012C 或 0x00C8)
  - SDIO_GetAllExtDevicePropInfo(0x9209)、SDIO_SetExtDevicePropValue(0x9205)、SDIO_ControlDevice(0x9207)
  - 事件通道推送 DevicePropChanged(0xC203) / ObjectAdded(0xC201)
  - 实时取景 GetObject(0xFFFFC002)、拍摄 GetObject(0xFFFFC001)
  - 存储卡对象：GetStorageIDs / GetObjectHandles / GetObjectInfo / GetThumb / GetPartialObject / GetObject

用法：
  python3 mock_camera.py --port 15740 --assets ./mock_assets [--one-param-only] [--no-caps] [--quiet]
"""

import argparse
import os
import shutil
import socket
import struct
import subprocess
import sys
import threading
import time
import zlib

# ---------------------------------------------------------------- 生成素材


def _write_png(path, w, h, pixel):
    raw = bytearray()
    for y in range(h):
        raw.append(0)
        for x in range(w):
            raw.extend(pixel(x, y))
    def chunk(tag, data):
        c = struct.pack(">I", len(data)) + tag + data
        return c + struct.pack(">I", zlib.crc32(tag + data) & 0xFFFFFFFF)
    png = b"\x89PNG\r\n\x1a\n"
    png += chunk(b"IHDR", struct.pack(">IIBBBBB", w, h, 8, 2, 0, 0, 0))
    png += chunk(b"IDAT", zlib.compress(bytes(raw), 9))
    png += chunk(b"IEND", b"")
    with open(path, "wb") as f:
        f.write(png)


def _png_to_jpeg(png_path, jpg_path):
    sips = shutil.which("sips")
    if not sips:
        raise RuntimeError("需要 macOS 的 sips 来生成测试 JPEG")
    subprocess.run([sips, "-s", "format", "jpeg", "-s", "formatOptions", "70", png_path, "--out", jpg_path],
                   check=True, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)


def ensure_assets(assets_dir):
    os.makedirs(assets_dir, exist_ok=True)
    specs = {
        "liveview.jpg": (64, 48, lambda x, y: (x * 4 % 256, y * 5 % 256, 255 - x * 3 % 256)),
        "photo1.jpg": (48, 32, lambda x, y: (255 - x * 5 % 256, y * 8 % 256, x * 2 % 256)),
        "photo2.jpg": (48, 32, lambda x, y: (x * 3 % 256, 255 - y * 7 % 256, (x + y) * 2 % 256)),
        "thumb.jpg": (16, 12, lambda x, y: (128, (x * 16) % 256, (y * 20) % 256)),
    }
    for name, (w, h, fn) in specs.items():
        jpg = os.path.join(assets_dir, name)
        if os.path.exists(jpg) and os.path.getsize(jpg) > 100:
            continue
        png = os.path.join(assets_dir, name + ".png")
        _write_png(png, w, h, fn)
        _png_to_jpeg(png, jpg)
        os.remove(png)
    raw = os.path.join(assets_dir, "raw.bin")
    if not os.path.exists(raw) or os.path.getsize(raw) != 5 * 1024 * 1024 + 123:
        block = bytes((i * 31 + 7) % 256 for i in range(65536))
        with open(raw, "wb") as f:
            remaining = 5 * 1024 * 1024 + 123
            while remaining > 0:
                n = min(remaining, len(block))
                f.write(block[:n])
                remaining -= n


# ---------------------------------------------------------------- PTP 工具

def ptp_string(s):
    if not s:
        return b"\x00"
    units = s.encode("utf-16-le")
    n = len(units) // 2 + 1
    return bytes([n]) + units + b"\x00\x00"


def enc_val(dtype, v):
    if dtype == 1: return struct.pack("<b", v)
    if dtype == 2: return struct.pack("<B", v & 0xFF)
    if dtype == 3: return struct.pack("<h", v)
    if dtype == 4: return struct.pack("<H", v & 0xFFFF)
    if dtype == 5: return struct.pack("<i", v)
    if dtype == 6: return struct.pack("<I", v & 0xFFFFFFFF)
    if dtype == 7: return struct.pack("<q", v)
    if dtype == 8: return struct.pack("<Q", v & 0xFFFFFFFFFFFFFFFF)
    raise ValueError("dtype %d" % dtype)


def dec_val(dtype, b):
    if dtype == 1: return int(struct.unpack("<b", b[:1])[0]), 1
    if dtype == 2: return int(struct.unpack("<B", b[:1])[0]), 1
    if dtype == 3: return int(struct.unpack("<h", b[:2])[0]), 2
    if dtype == 4: return int(struct.unpack("<H", b[:2])[0]), 2
    if dtype == 5: return int(struct.unpack("<i", b[:4])[0]), 4
    if dtype == 6: return int(struct.unpack("<I", b[:4])[0]), 4
    if dtype == 7: return int(struct.unpack("<q", b[:8])[0]), 8
    if dtype == 8: return int(struct.unpack("<Q", b[:8])[0]), 8
    raise ValueError("dtype %d" % dtype)


OK = 0x2001
ERR_GENERAL = 0x2002
ERR_NOT_SUPPORTED = 0x2005
ERR_INVALID_PARAM = 0x201D
ERR_INVALID_HANDLE = 0x2009
ERR_BUSY = 0x2019


class Prop:
    def __init__(self, code, dtype, getset, enabled, current, default=None, form=0,
                 minimum=0, maximum=0, step=0, settable=None, supported=None):
        self.code = code
        self.dtype = dtype
        self.getset = getset
        self.enabled = enabled
        self.current = current if default is None else current
        self.default = current if default is None else default
        self.form = form
        self.minimum = minimum
        self.maximum = maximum
        self.step = step
        self.settable = settable or []
        self.supported = supported or []


def serialize_props(props):
    out = struct.pack("<Q", len(props))
    for p in props:
        out += struct.pack("<HHBB", p.code, p.dtype, p.getset, p.enabled)
        out += enc_val(p.dtype, p.default)
        out += enc_val(p.dtype, p.current)
        out += bytes([p.form])
        if p.form == 1:
            out += enc_val(p.dtype, p.minimum) + enc_val(p.dtype, p.maximum) + enc_val(p.dtype, p.step)
        elif p.form == 2:
            out += struct.pack("<H", len(p.settable)) + b"".join(enc_val(p.dtype, v) for v in p.settable)
            out += struct.pack("<H", len(p.supported)) + b"".join(enc_val(p.dtype, v) for v in p.supported)
    return out


def build_device_info():
    ops = [0x1001, 0x1002, 0x1003, 0x1004, 0x1007, 0x1008, 0x1009, 0x100A, 0x101B,
           0x9201, 0x9202, 0x9205, 0x9207, 0x9209]
    events = [0xC201, 0xC203, 0xC206]
    props = [0x5005, 0x5007, 0x500A, 0x5010, 0xD20D, 0xD213, 0xD215, 0xD21D, 0xD21E, 0xD221, 0xD222, 0xD25A]
    out = struct.pack("<HIH", 100, 0x0000000C, 1) + ptp_string("Sony Camera Remote Command") + struct.pack("<H", 0)
    for arr in (ops, events, props, [], [0x3801, 0xB101]):
        out += struct.pack("<I", len(arr)) + b"".join(struct.pack("<H", x) for x in arr)
    out += ptp_string("SONY") + ptp_string("ILCE-7M4") + ptp_string("2.00") + ptp_string("MOCK00000001")
    return out


def build_caps(prop_codes, control_codes):
    out = struct.pack("<H", 0) + struct.pack("<I", len(prop_codes))
    out += b"".join(struct.pack("<H", c) for c in prop_codes)
    out += struct.pack("<I", len(control_codes) * 2)
    out += b"".join(struct.pack("<H", c) for c in control_codes)
    return out


def build_object_info(obj):
    out = struct.pack("<IHHI", obj["storage"], obj["format"], 0, len(obj["data"]))
    out += struct.pack("<HIII", 0, 0, 0, 0)          # thumb format/size/w/h
    out += struct.pack("<II", obj["width"], obj["height"])
    out += struct.pack("<IHII", 0, 0, 0, 0)          # parent, assoc type, assoc desc, sequence
    out += ptp_string(obj["name"]) + ptp_string(obj["date"]) + ptp_string(obj["date"]) + ptp_string("")
    return out


# ---------------------------------------------------------------- 相机状态

class CameraState:
    def __init__(self, assets_dir, one_param_only=False, no_caps=False, quiet=False):
        self.lock = threading.RLock()
        self.assets_dir = assets_dir
        self.one_param_only = one_param_only
        self.no_caps = no_caps
        self.quiet = quiet
        self.event_sock = None
        self.event_lock = threading.Lock()
        self.event_txid = 0

        def asset(name):
            with open(os.path.join(assets_dir, name), "rb") as f:
                return f.read()

        self.liveview_jpeg = asset("liveview.jpg")
        self.photo1 = asset("photo1.jpg")
        self.photo2 = asset("photo2.jpg")
        self.thumb = asset("thumb.jpg")
        self.raw = asset("raw.bin")

        self.captured = None
        self.movie_pending = False

        self.props = {p.code: p for p in [
            Prop(0x5007, 4, 1, 1, 400, form=2, settable=[280, 350, 400, 450, 560, 630, 710, 800],
                 supported=[280, 350, 400, 450, 560, 630, 710, 800]),
            Prop(0xD20D, 6, 1, 1, 0x000100FA, form=2,
                 settable=[0x1000FA0, 0x10007D0, 0x10003E8, 0x10001F4, 0x10000FA, 0x100007D, 0x100003C, 0x100001E],
                 supported=[0x1000FA0, 0x10007D0, 0x10003E8, 0x10001F4, 0x10000FA, 0x100007D, 0x100003C, 0x100001E]),
            Prop(0xD21E, 6, 1, 1, 400, form=2, settable=[100, 200, 400, 800, 1600, 3200], supported=[100, 200, 400, 800, 1600, 3200]),
            Prop(0x5010, 3, 1, 1, 0, form=1, minimum=-9, maximum=9, step=3),
            Prop(0x5005, 4, 1, 1, 0x0002, form=2, settable=[0x0002, 0x0004, 0x0005, 0x0006], supported=[0x0002, 0x0004, 0x0005, 0x0006]),
            Prop(0x500A, 4, 0, 1, 2, form=2, settable=[1, 2], supported=[1, 2]),
            Prop(0xD213, 2, 0, 1, 0, form=2, settable=[0, 1, 2, 6], supported=[0, 1, 2, 6]),
            Prop(0xD215, 6, 0, 1, 0),
            Prop(0xD221, 4, 0, 1, 1),
            Prop(0xD222, 2, 1, 1, 0x10, form=2, settable=[0x10, 0x11], supported=[0x10, 0x11]),
            Prop(0xD25A, 2, 1, 1, 0, form=2, settable=[0, 1], supported=[0, 1]),
            Prop(0xD20E, 2, 0, 1, 3),
            Prop(0xD21D, 2, 0, 1, 0),
        ]}

        self.objects = [
            {"handle": 0x1001, "storage": 0x00010001, "format": 0x3801, "name": "DSC00001.JPG",
             "date": "20261220T101500", "width": 48, "height": 32, "data": self.photo1},
            {"handle": 0x1002, "storage": 0x00010001, "format": 0xB101, "name": "DSC00002.ARW",
             "date": "20261220T101530", "width": 7008, "height": 4672, "data": self.raw},
            {"handle": 0x1003, "storage": 0x00010001, "format": 0x3801, "name": "DSC00003.JPG",
             "date": "20261221T091000", "width": 48, "height": 32, "data": self.photo2},
        ]
        self.caps = build_caps(sorted(self.props.keys()),
                               [0xD2C1, 0xD2C2, 0xD2C3, 0xD2C8, 0xD2F1, 0xF001, 0xD313, 0xD2D1])
        self.log(f"mock camera ready (assets={assets_dir}, one_param_only={one_param_only}, no_caps={no_caps})")

    def log(self, msg):
        if not self.quiet:
            print("[mock]", msg, flush=True)

    # ---------- 事件

    def attach_event_socket(self, sock):
        with self.event_lock:
            self.event_sock = sock

    def send_event(self, code, params=()):
        with self.event_lock:
            sock = self.event_sock
            if sock is None:
                return
            self.event_txid += 1
            payload = struct.pack("<HI", code, self.event_txid & 0xFFFF) + b"".join(struct.pack("<I", p) for p in params)
            pkt = struct.pack("<II", 8 + len(payload), 8) + payload
            try:
                sock.sendall(pkt)
            except OSError:
                self.event_sock = None

    def set_prop_internal(self, code, value, notify=True):
        p = self.props.get(code)
        if p is None:
            return
        p.current = value
        if notify:
            self.send_event(0xC203, [code])

    # ---------- 属性 / 控制

    def check_param_style(self, params):
        if self.one_param_only and len(params) != 1:
            return False
        if len(params) not in (1, 2):
            return False
        return True

    def op_set_prop(self, params, outdata):
        if not self.check_param_style(params):
            return ERR_INVALID_PARAM, [], None
        code = params[0] & 0xFFFF
        p = self.props.get(code)
        if p is None:
            return 0x200A, [], None
        if p.getset != 1 or p.enabled != 1:
            return 0x200F, [], None
        try:
            value, _ = dec_val(p.dtype, outdata)
        except Exception:
            return ERR_INVALID_PARAM, [], None
        if p.form == 2 and value not in p.settable:
            return ERR_INVALID_PARAM, [], None
        if p.form == 1 and not (p.minimum <= value <= p.maximum):
            return ERR_INVALID_PARAM, [], None
        self.set_prop_internal(code, value)
        self.log("set prop 0x%04X = %d" % (code, value))
        return OK, [], None

    def op_control(self, params, outdata):
        if not self.check_param_style(params):
            return ERR_INVALID_PARAM, [], None
        code = params[0] & 0xFFFF
        value = struct.unpack("<H", outdata[:2])[0] if len(outdata) >= 2 else 0
        self.log("control 0x%04X value=%d" % (code, value))
        if code == 0xD2C1:          # S1 半按
            if value == 2:
                with self.lock:
                    self.set_prop_internal(0xD213, 1)
                threading.Thread(target=self._focus_later, daemon=True).start()
            elif value == 1:
                with self.lock:
                    if self.props[0xD213].current != 0:
                        self.set_prop_internal(0xD213, 0)
            return OK, [], None

        if code == 0xD2C2:          # S2 全按
            if value == 1:
                with self.lock:
                    self.captured = self.photo1
                    new_handle = 0x1004 + len(self.objects) - 3
                    self.objects.append({"handle": new_handle, "storage": 0x00010001, "format": 0x3801,
                                         "name": "DSC%05d.JPG" % (len(self.objects) + 1),
                                         "date": "20261222T120000", "width": 48, "height": 32,
                                         "data": self.photo1})
                    self.set_prop_internal(0xD215, 0x8000)
                    self.send_event(0xC201, [new_handle])
            return OK, [], None

        if code in (0xF001, 0xD2C8):  # 录像
            if value == 2:
                self.movie_pending = True
            elif value == 1 and self.movie_pending:
                self.movie_pending = False
                with self.lock:
                    self.set_prop_internal(0xD21D, 0 if self.props[0xD21D].current else 1)
            return OK, [], None

        return OK, [], None

    def _focus_later(self):
        time.sleep(0.15)
        with self.lock:
            if self.props[0xD213].current == 1:
                self.set_prop_internal(0xD213, 2)

    # ---------- 对象

    def op_get_object_handles(self, params):
        with self.lock:
            handles = [o["handle"] for o in self.objects]
        data = struct.pack("<I", len(handles)) + b"".join(struct.pack("<I", h) for h in handles)
        return OK, [], data

    def op_get_object_info(self, params):
        handle = params[0]
        if handle == 0xFFFFC002:
            obj = {"storage": 0, "format": 0x3801, "name": "LIVEVIEW.JPG", "date": "20261222T120000",
                   "width": 64, "height": 48, "data": self.liveview_jpeg}
            return OK, [], build_object_info(obj)
        if handle == 0xFFFFC001:
            with self.lock:
                if self.props[0xD215].current >= 0x8000 and self.captured is not None:
                    obj = {"storage": 0, "format": 0x3801, "name": "CAPTURE.JPG", "date": "20261222T120000",
                           "width": 48, "height": 32, "data": self.captured}
                    return OK, [], build_object_info(obj)
            return ERR_INVALID_HANDLE, [], None
        with self.lock:
            for o in self.objects:
                if o["handle"] == handle:
                    return OK, [], build_object_info(o)
        return ERR_INVALID_HANDLE, [], None

    def op_get_object(self, params):
        handle = params[0]
        if handle == 0xFFFFC002:
            lv = self.liveview_jpeg
            header = struct.pack("<IIII", 16, len(lv), 0, 0)
            return OK, [], header + lv
        if handle == 0xFFFFC001:
            with self.lock:
                if self.props[0xD215].current >= 0x8000 and self.captured is not None:
                    return OK, [], self.captured
            return ERR_INVALID_HANDLE, [], None
        with self.lock:
            for o in self.objects:
                if o["handle"] == handle:
                    return OK, [], o["data"]
        return ERR_INVALID_HANDLE, [], None

    def op_get_thumb(self, params):
        with self.lock:
            for o in self.objects:
                if o["handle"] == params[0]:
                    return OK, [], self.thumb
        return ERR_INVALID_HANDLE, [], None

    def op_get_partial(self, params):
        handle, offset, count = params[0], params[1], params[2]
        with self.lock:
            target = None
            for o in self.objects:
                if o["handle"] == handle:
                    target = o["data"]
                    break
        if target is None:
            return ERR_INVALID_HANDLE, [], None
        if offset >= len(target):
            return OK, [], b""
        chunk = target[offset:offset + count]
        return OK, [], chunk

    # ---------- 主分发

    def handle_op(self, opcode, params, outdata):
        with self.lock:
            if opcode == 0x1001:
                return OK, [], build_device_info()
            if opcode == 0x1002:
                return OK, [], None
            if opcode == 0x1003:
                return OK, [], None
            if opcode == 0x9201:  # SDIO_Connect
                phase = params[0] if params else 0
                if phase in (1, 2, 3):
                    self.log("SDIO_Connect phase %d" % phase)
                    return OK, [], None
                return ERR_INVALID_PARAM, [], None
            if opcode == 0x9202:  # SDIO_GetExtDeviceInfo
                if params == [0x012C, 1] and not self.no_caps:
                    return OK, [], self.caps
                if params == [0x00C8]:
                    return OK, [], struct.pack("<H", 0x012C)
                return ERR_INVALID_PARAM, [], None
            if opcode == 0x9209:  # SDIO_GetAllExtDevicePropInfo
                return OK, [], serialize_props([self.props[k] for k in sorted(self.props.keys())])
            if opcode == 0x9205:
                return self.op_set_prop(params, outdata)
            if opcode == 0x9207:
                return self.op_control(params, outdata)
            if opcode == 0x1004:
                return OK, [], struct.pack("<II", 1, 0x00010001)
            if opcode == 0x1007:
                return self.op_get_object_handles(params)
            if opcode == 0x1008:
                return self.op_get_object_info(params)
            if opcode == 0x1009:
                return self.op_get_object(params)
            if opcode == 0x100A:
                return self.op_get_thumb(params)
            if opcode == 0x101B:
                return self.op_get_partial(params)
            return ERR_NOT_SUPPORTED, [], None


# ---------------------------------------------------------------- 网络服务

def recvn(sock, n):
    buf = bytearray()
    while len(buf) < n:
        try:
            chunk = sock.recv(n - len(buf))
        except OSError:
            return None
        if not chunk:
            return None
        buf.extend(chunk)
    return bytes(buf)


def send_response(conn, txid, code, params, data):
    if data:
        start = struct.pack("<II", 20, 9) + struct.pack("<IQ", txid, len(data))
        conn.sendall(start)
        end = struct.pack("<II", 12 + len(data), 12) + struct.pack("<I", txid) + data
        conn.sendall(end)
    payload = struct.pack("<HI", code, txid) + b"".join(struct.pack("<I", p) for p in params)
    conn.sendall(struct.pack("<II", 8 + len(payload), 7) + payload)


def serve_command_conn(conn, state, guid):
    # 第一个包必须是 Init_Command_Request
    hdr = recvn(conn, 8)
    if not hdr:
        conn.close()
        return
    length, ptype = struct.unpack("<II", hdr)
    body = recvn(conn, length - 8) if length > 8 else b""
    if ptype != 1:
        state.log("首包不是 Init_Command_Request（type=%d）" % ptype)
        conn.close()
        return
    # Init_Command_Ack: connNumber + GUID + name + version
    name = "MockSonyCamera".encode("utf-16-le") + b"\x00\x00"
    ack_body = struct.pack("<I", 1) + guid + name + struct.pack("<I", 0x00010000)
    conn.sendall(struct.pack("<II", 8 + len(ack_body), 2) + ack_body)
    state.log("Init_Command 完成，等待事件通道")

    while True:
        hdr = recvn(conn, 8)
        if not hdr:
            break
        length, ptype = struct.unpack("<II", hdr)
        if length < 8 or length > 64 * 1024 * 1024:
            state.log("非法包长度 %d" % length)
            break
        payload = recvn(conn, length - 8) if length > 8 else b""
        if payload is None:
            break
        if ptype != 6:
            continue  # 可能是数据阶段残留包，忽略
        if len(payload) < 10:
            continue
        data_phase, opcode, txid = struct.unpack("<IHI", payload[:10])
        params = []
        off = 10
        while off + 4 <= len(payload):
            params.append(struct.unpack("<I", payload[off:off + 4])[0])
            off += 4
        outdata = b""
        if data_phase == 2:
            buf = bytearray()
            while True:
                h2 = recvn(conn, 8)
                if not h2:
                    return
                l2, t2 = struct.unpack("<II", h2)
                p2 = recvn(conn, l2 - 8) if l2 > 8 else b""
                if p2 is None:
                    return
                if t2 == 9:
                    continue
                if t2 == 10:
                    buf.extend(p2[4:])
                elif t2 == 12:
                    buf.extend(p2[4:])
                    break
            outdata = bytes(buf)
        try:
            code, rparams, data = state.handle_op(opcode, params, outdata)
        except Exception as exc:  # 不让单条命令打断连接
            state.log("处理 0x%04X 出错：%r" % (opcode, exc))
            code, rparams, data = ERR_GENERAL, [], None
        try:
            send_response(conn, txid, code, rparams, data)
        except OSError:
            break
    try:
        conn.close()
    except OSError:
        pass
    state.log("命令通道关闭")


def serve_event_conn(conn, state):
    hdr = recvn(conn, 8)
    if not hdr:
        conn.close()
        return
    length, ptype = struct.unpack("<II", hdr)
    body = recvn(conn, length - 8) if length > 8 else b""
    if ptype != 3:
        conn.close()
        return
    conn_num = struct.unpack("<I", body[:4])[0] if len(body) >= 4 else 0
    conn.sendall(struct.pack("<III", 12, 4, conn_num))
    state.attach_event_socket(conn)
    state.log("事件通道已建立 (conn=%d)" % conn_num)
    try:
        while True:
            data = conn.recv(1024)
            if not data:
                break
    except OSError:
        pass
    try:
        conn.close()
    except OSError:
        pass


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--port", type=int, default=15740)
    parser.add_argument("--assets", default=os.path.join(os.path.dirname(os.path.abspath(__file__)), "mock_assets"))
    parser.add_argument("--one-param-only", action="store_true")
    parser.add_argument("--no-caps", action="store_true")
    parser.add_argument("--quiet", action="store_true")
    parser.add_argument("--ready-file", default=None, help="启动完成后写入该文件，便于测试脚本等待")
    args = parser.parse_args()

    ensure_assets(args.assets)
    state = CameraState(args.assets, one_param_only=args.one_param_only, no_caps=args.no_caps, quiet=args.quiet)
    guid = bytes(range(1, 17))

    srv = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
    srv.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
    srv.bind(("127.0.0.1", args.port))
    srv.listen(8)
    state.log("listening on 127.0.0.1:%d" % args.port)
    if args.ready_file:
        with open(args.ready_file, "w") as f:
            f.write(str(args.port))

    while True:
        conn, _addr = srv.accept()
        conn.setsockopt(socket.IPPROTO_TCP, socket.TCP_NODELAY, 1)
        # 用 peek 区分命令通道 / 事件通道
        try:
            peek = b""
            deadline = time.time() + 2.0
            while len(peek) < 8 and time.time() < deadline:
                chunk = conn.recv(8, socket.MSG_PEEK)
                if not chunk:
                    break
                peek = chunk
                if len(peek) < 8:
                    time.sleep(0.005)
        except OSError:
            conn.close()
            continue
        if len(peek) < 8:
            conn.close()
            continue
        _len, ptype = struct.unpack("<II", peek)
        if ptype == 1:
            threading.Thread(target=serve_command_conn, args=(conn, state, guid), daemon=True).start()
        elif ptype == 3:
            threading.Thread(target=serve_event_conn, args=(conn, state), daemon=True).start()
        else:
            conn.close()


if __name__ == "__main__":
    main()