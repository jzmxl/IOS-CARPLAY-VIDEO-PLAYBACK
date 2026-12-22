"""A stand-in Home Assistant for tests. Every name and picture here is invented."""
import asyncio, io, json, logging, pathlib, time
from datetime import datetime, timedelta, timezone

from aiohttp import WSMsgType, web
from PIL import Image, ImageDraw

TOKEN = "test-token"
STREAM = pathlib.Path(__file__).parent / "stream"
BELL, PERSON = "binary_sensor.demo_doorbell_visitor", "binary_sensor.driveway_person_occupancy"
sensors = {BELL: "off", PERSON: "off"}
rings = [datetime.now(timezone.utc) - timedelta(minutes=95)]
sockets, leaks = {}, []
frozen = set()


def iso(t): return t.isoformat()


def states():
    now = iso(datetime.now(timezone.utc))
    cam = lambda i, n, s, **a: {"entity_id": f"camera.{i}", "state": s, "last_changed": now, "attributes": {"friendly_name": n, **a}}
    sen = lambda i, n: {"entity_id": i, "state": sensors[i], "last_changed": now, "attributes": {"friendly_name": n}}
    return [cam("driveway", "Driveway", "recording", client_id="frigate", camera_name="driveway", supported_features=2),
            cam("demo_doorbell_fluent", "Front Door", "idle", supported_features=2),
            cam("shed", "Shed", "idle", client_id="frigate", camera_name="shed", supported_features=0),
            cam("attic", "Attic", "unavailable"),
            sen(BELL, "Front Door Visitor"), sen(PERSON, "Driveway Person occupancy")]


def picture(name, size=(1280, 720)):
    w, h = size
    im = Image.new("RGB", size, (120, 160, 200))
    d = ImageDraw.Draw(im)
    d.rectangle([0, h * .55, w, h], fill=(96, 120, 90))
    d.polygon([(w * .3, h), (w * .7, h), (w * .55, h * .55), (w * .45, h * .55)], fill=(150, 150, 155))
    d.ellipse([w * .46, h * .32, w * .54, h * .46], fill=(224, 184, 150))
    d.rectangle([w * .44, h * .46, w * .56, h * .82], fill=(190, 60, 50))
    d.text((20, 20), f"{name} {time.strftime('%H:%M:%S')}", fill="white")
    out = io.BytesIO()
    im.save(out, "JPEG", quality=88)
    return web.Response(body=out.getvalue(), content_type="image/jpeg")


@web.middleware
async def auth(request, handler):
    if request.path.startswith("/api/") and not request.path.startswith(("/api/websocket", "/api/hls/")):
        if request.headers.get("Authorization") != f"Bearer {TOKEN}":
            return web.Response(status=401)
    return await handler(request)


async def camera(request):
    name = request.match_info["id"]
    if name == "camera.attic": return web.Response(status=500)
    return picture(name)


async def history(request):
    out = []
    for s in request.query["filter_entity_id"].split(","):
        rows = [{"entity_id": s, "state": "off", "last_changed": iso(datetime.now(timezone.utc) - timedelta(hours=24))}]
        for r in rings if s == BELL else []:
            rows += [{"state": "on", "last_changed": iso(r)}, {"state": "off", "last_changed": iso(r + timedelta(seconds=4))}]
        out.append(rows)
    return web.json_response(out)


def frigate_events(cameras, limit):
    now = time.time()
    all_ = [("driveway", "person", 1200, None), ("driveway", "car", 5400, None), ("shed", "cat", 9000, ["Tiddles", 0.9]), ("driveway", "person", 20000, None)]
    return [{"id": f"{now - ago:.3f}-ev{i}", "camera": c, "label": l, "zones": [], "start_time": now - ago, "end_time": now - ago + 9,
             "has_snapshot": True, "sub_label": sub} for i, (c, l, ago, sub) in enumerate(all_) if c in cameras][:limit]


async def set_sensor(entity, value):
    sensors[entity] = value
    for ws, sub in list(sockets.items()):
        if sub and ws not in frozen and entity in sub[1]:
            await ws.send_json({"id": sub[0], "type": "event", "event": {"c": {entity: {"+": {"s": value, "lc": time.time()}}}}})


async def websocket(request):
    ws = web.WebSocketResponse()
    await ws.prepare(request)
    await ws.send_json({"type": "auth_required", "ha_version": "2026.12.2"})
    if (await ws.receive_json()).get("access_token") != TOKEN:
        await ws.send_json({"type": "auth_invalid", "message": "Invalid access token"})
        await ws.close()
        return ws
    await ws.send_json({"type": "auth_ok", "ha_version": "2026.12.2"})
    sockets[ws] = None
    async for m in ws:
        if m.type != WSMsgType.TEXT: break
        if ws in frozen: continue
        q = json.loads(m.data)
        reply = lambda r: ws.send_json({"id": q["id"], "type": "result", "success": True, "result": r})
        if q["type"] == "ping": await ws.send_json({"id": q["id"], "type": "pong"})
        elif q["type"] == "subscribe_entities":
            sockets[ws] = (q["id"], q["entity_ids"])
            await reply(None)
            await ws.send_json({"id": q["id"], "type": "event", "event": {"a": {e: {"s": sensors.get(e, "off"), "a": {}} for e in q["entity_ids"]}}})
        elif q["type"] == "frigate/events/get": await reply(json.dumps(frigate_events(q["cameras"], q["limit"])))
        elif q["type"] == "camera/stream": await reply({"url": "/api/hls/demo/index.m3u8"})
        else: await ws.send_json({"id": q["id"], "type": "result", "success": False, "error": {"code": "unknown_command", "message": "Unknown command."}})
    sockets.pop(ws, None)
    return ws


async def ring(_):
    rings.append(datetime.now(timezone.utc))
    await set_sensor(BELL, "on")
    asyncio.get_running_loop().call_later(2, lambda: asyncio.ensure_future(set_sensor(BELL, "off")))
    return web.Response(text="ok")


async def drop(_):
    for ws in list(sockets): await ws.close()
    return web.Response(text="ok")


async def freeze(_):
    """Open connections go silent without closing, like a phone in a tunnel. New ones work."""
    frozen.update(sockets)
    return web.Response(text="ok")


async def login(request):
    if request.headers.get("Authorization"): leaks.append(request.path)
    return web.Response(text="<html>login</html>", content_type="text/html")


async def moved(request):
    raise web.HTTPFound(f"http://127.0.0.1:{request.url.port}/login")


app = web.Application(middlewares=[auth])
app.add_routes([
    web.get("/api/states", lambda r: _json(states())), web.get("/api/camera_proxy/{id}", camera),
    web.get("/api/history/period/{t}", history), web.get("/api/websocket", websocket),
    web.get("/api/frigate/notifications/{id}/thumbnail.jpg", lambda r: _pic()), web.static("/api/hls/demo", STREAM),
    web.post("/test/ring", ring), web.post("/test/drop", drop), web.post("/test/freeze", freeze), web.get("/login", login),
    web.get("/test/leaks", lambda r: _json(leaks)), web.get("/moved", moved)])


async def _json(v): return web.json_response(v)
async def _pic(): return picture("event", (320, 320))


if __name__ == "__main__":
    logging.basicConfig(level=logging.INFO, format="%(asctime)s %(message)s")
    web.run_app(app, host="0.0.0.0", port=8123, access_log_format='%r %s %b')
