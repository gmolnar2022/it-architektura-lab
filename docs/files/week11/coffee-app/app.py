import os
import socket
from flask import Flask, redirect, render_template_string
import redis

app = Flask(__name__)
db = redis.Redis(host=os.getenv("REDIS_HOST", "localhost"), port=6379,
                 decode_responses=True, socket_connect_timeout=2, socket_timeout=2)
HTML = """<!DOCTYPE html>
<html lang="en"><head><meta charset="UTF-8"><title>Cloud Coffee Shop</title>
<style>
body {font-family:Arial,sans-serif;background:#f4ede4;color:#35251c;max-width:700px;margin:40px auto;padding:16px}
.card {background:white;padding:20px;margin:15px 0;border-radius:12px}
button {background:#795035;color:white;padding:12px 20px;border:0;border-radius:6px;cursor:pointer}
</style></head><body>
<h1>Cloud Coffee Shop</h1><p>IT Architecture - AWS Container Lab</p>
<div class="card"><h2>Espresso: {{ espresso }}</h2><form method="post" action="/order/espresso"><button>Order espresso</button></form></div>
<div class="card"><h2>Cappuccino: {{ cappuccino }}</h2><form method="post" action="/order/cappuccino"><button>Order cappuccino</button></form></div>
<div class="card"><p style="color:green">Redis connected</p><p>Version: {{ version }}</p><p>Container: {{ hostname }}</p><p>Database host: {{ dbhost }}</p><p>Cloud platform: AWS EC2</p></div>
</body></html>"""

@app.get("/")
def index():
    return render_template_string(HTML, espresso=db.get("espresso") or 0,
        cappuccino=db.get("cappuccino") or 0, version=os.getenv("APP_VERSION", "1.0"),
        hostname=socket.gethostname(), dbhost=os.getenv("REDIS_HOST", "localhost"))

@app.post("/order/<coffee>")
def order(coffee):
    if coffee in ("espresso", "cappuccino"):
        db.incr(coffee)
    return redirect("/")

@app.get("/health")
def health():
    try:
        db.ping()
        return {"status": "ok", "database": "connected"}
    except redis.RedisError:
        return {"status": "error"}, 503
