"""Server-rendered guest pages. Inline CSS only: no scripts, no fonts or assets from elsewhere, no tracking."""
import json
from datetime import datetime
from html import escape

CSS = """
:root{--paper:#F4EFE6;--ink:#151311;--mute:#736B5F;--rule:#D8CFBF;--red:#C2361F}
*{box-sizing:border-box;margin:0;padding:0}
html{background:var(--paper);color:var(--ink);-webkit-text-size-adjust:100%}
body{font:16px/1.5 -apple-system,BlinkMacSystemFont,"Helvetica Neue",Helvetica,Arial,sans-serif;
  max-width:600px;margin:0 auto;padding:max(20px,env(safe-area-inset-top)) 24px max(40px,env(safe-area-inset-bottom))}
.top{display:flex;justify-content:space-between;align-items:baseline;padding-bottom:12px;
  border-bottom:2px solid var(--ink);font-size:11px;letter-spacing:.16em;text-transform:uppercase}
.mark{font-weight:800;font-size:13px;letter-spacing:.28em}
.mark i{display:inline-block;width:7px;height:7px;border-radius:50%;background:var(--red);margin-left:6px;vertical-align:1px}
h1{font-size:clamp(52px,17vw,92px);line-height:.9;letter-spacing:-.045em;font-weight:800;margin:44px 0 18px}
.lede{display:flex;gap:18px;font-size:13px;color:var(--mute);letter-spacing:.02em}
.lede b{color:var(--ink);font-weight:600}
.hero{margin:40px 0 0;display:flex;justify-content:center}
.hero img{display:block;max-width:100%;max-height:80vh;width:auto;height:auto;background:#fff;outline:1px solid var(--rule)}
.save{display:block;margin-top:28px;padding:19px 22px;background:var(--ink);color:var(--paper);text-decoration:none;
  font-weight:700;font-size:17px;letter-spacing:.01em;display:flex;justify-content:space-between;align-items:center}
.save:active{background:#000;transform:translateY(1px)}
.tip{margin-top:14px;font-size:13px;color:var(--mute);line-height:1.45}
.label{display:flex;justify-content:space-between;align-items:baseline;margin:64px 0 18px;padding-bottom:10px;
  border-bottom:1px solid var(--ink);font-size:11px;letter-spacing:.16em;text-transform:uppercase}
.label b{font-weight:800}
.grid{display:grid;grid-template-columns:1fr 1fr;gap:26px 16px}
figure img{display:block;width:100%;height:auto;background:#fff}
figcaption{display:flex;justify-content:space-between;align-items:baseline;margin-top:9px;font-size:13px}
figcaption span{font-variant-numeric:tabular-nums;letter-spacing:.08em;color:var(--mute)}
figcaption a{color:var(--ink);font-weight:700;text-decoration:none;border-bottom:1.5px solid var(--ink);padding:6px 0 1px}
.until{margin-top:72px;padding-top:18px;border-top:2px solid var(--ink)}
.until p{font-size:22px;line-height:1.2;font-weight:700;letter-spacing:-.015em}
.until small{display:block;margin-top:10px;font-size:13px;color:var(--mute)}
footer{margin-top:40px;font-size:11px;letter-spacing:.16em;text-transform:uppercase;color:var(--mute)}
.gone{min-height:70vh;display:flex;flex-direction:column;justify-content:center}
.gone p{font-size:17px;max-width:30em;color:var(--mute)}
"""


def _page(brand: str, title: str, body: str) -> str:
    b = escape(brand)
    return f"""<!DOCTYPE html>
<html lang="en"><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1,viewport-fit=cover">
<meta name="robots" content="noindex,nofollow,noarchive"><meta name="referrer" content="no-referrer">
<meta name="format-detection" content="telephone=no"><meta name="theme-color" content="#F4EFE6">
<title>{escape(title)} · {b}</title><style>{CSS}</style></head>
<body>
<header class="top"><span class="mark">{b}<i></i></span><span>Photo booth</span></header>
{body}
<footer>{b} · No account · No tracking</footer>
</body></html>"""


def _when(ts: int, tz) -> datetime:
    return datetime.fromtimestamp(ts, tz)


def _fmt(dt: datetime) -> str:
    return f"{dt:%a} {dt.day} {dt:%b}, {dt:%H:%M}"


def download(brand: str, tz, row) -> str:
    t = row["token"]
    meta = json.loads(row["meta"])
    taken, until = _when(row["created_at"], tz), _when(row["expires_at"], tz)
    zone = until.tzname() or "UTC"
    sw, sh = meta["strip"]
    n = row["photos"]
    photos = "".join(
        f'<figure><img src="/s/{t}/photo/{i}.jpg" width="{w}" height="{h}" alt="Photo {i}" loading="lazy">'
        f'<figcaption><span>{i:02d} / {n:02d}</span><a href="/s/{t}/photo/{i}.jpg?dl=1" download>Save</a></figcaption></figure>'
        for i, (w, h) in enumerate(meta["photos"], 1))
    photo_section = f"""
<div class="label"><b>Singles</b><span>{n} photo{'s' if n != 1 else ''}</span></div>
<div class="grid">{photos}</div>""" if n else ""
    body = f"""
<main>
<h1>Yours<br>to keep.</h1>
<div class="lede"><span>Taken <b>{taken.day} {taken:%B %Y}</b></span><span>{taken:%H:%M}</span></div>
<div class="hero"><img src="/s/{t}/strip.jpg" width="{sw}" height="{sh}" alt="Your photo strip"></div>
<a class="save" href="/s/{t}/strip.jpg?dl=1" download><span>Save the strip</span><span aria-hidden="true">↓</span></a>
<p class="tip">On iPhone, press and hold any photo and choose <b>Save to Photos</b>. On Android, tap Save.</p>
{photo_section}
<section class="until">
<p>Available until<br>{_fmt(until)} <span style="font-weight:400">{escape(zone)}</span></p>
<small>After that these photos are deleted for good. This link is private: only people you share it with can open it.</small>
</section>
</main>"""
    return _page(brand, "Your photos", body)


def not_found(brand: str, hours: int) -> str:
    body = f"""
<main class="gone">
<h1>This one<br>has faded.</h1>
<p>The link is wrong or has expired. Photos from {escape(brand)} are kept for about {hours} hours and then deleted for good,
so nothing lingers. If you just took them, scan the code on the booth screen again.</p>
</main>"""
    return _page(brand, "Not found", body)
