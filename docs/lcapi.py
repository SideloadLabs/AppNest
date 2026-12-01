#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""
lcapi.py — command-line client for the LiveContainer HTTP API

Depends only on the Python standard library (http.client / hashlib / argparse); runs on Windows / macOS / Linux.

Why it is built this way (all of these were hit in real use):
  1. curl --data-binary runs out of memory on uploads >1GB, so this client streams the data itself and sets
     Content-Length explicitly (the server does not support chunked; sending chunked gets a 411).
  2. The server uses a new connection for every request (Connection: close, no keep-alive),
     so a new HTTPConnection is created for each request here.
  3. The server replaces "+" with a space when parsing the query, so "+" in a path must be encoded as %2B.
  4. When the app is not in the foreground the TCP handshake succeeds but no data comes back, which looks like a hang;
     this tool prints a clear hint after the timeout instead of waiting forever.
  5. A guest app's data container is created lazily on first launch, so writing to Documents right after install
     fails with path-not-found — hence the wait-container subcommand.

Usage examples:
  export LC_TOKEN=xxxxxxxx
  python lcapi.py --host 192.168.2.4 --port 8888 status
  python lcapi.py apps --hidden
  python lcapi.py container org.nxnative.0400c3f00006e000
  python lcapi.py wait-container org.nxnative.0400c3f00006e000
  python lcapi.py ls /private/Applications
  python lcapi.py install MyApp.ipa --overwrite
  python lcapi.py upload RomFS.img "/private/Data/Application/<UUID>/Documents/RomFS.img"
  python lcapi.py download "/shared/a.bin" -o a.bin
  python lcapi.py verify RomFS.img "/private/Data/Application/<UUID>/Documents/RomFS.img"
  python lcapi.py mv /shared/a.bin /shared/b.bin
  python lcapi.py rm /shared/b.bin

Configuration priority: command-line arguments > environment variables (LC_HOST/LC_PORT/LC_TOKEN) > ~/.lcapi.json
"""

import argparse
import hashlib
import http.client
import json
import os
import posixpath
import socket
import sys
import time
import urllib.parse

# The Windows console defaults to cp936 and chokes on non-ASCII file names; force utf-8 everywhere
for _stream in (sys.stdout, sys.stderr):
    try:
        _stream.reconfigure(encoding="utf-8", errors="replace")
    except Exception:
        pass

__version__ = "1.0.0"

CHUNK = 4 * 1024 * 1024          # chunk size for streaming reads/writes
PROGRESS_EVERY = 5.0             # progress refresh interval (seconds)
CONFIG_PATH = os.path.join(os.path.expanduser("~"), ".lcapi.json")


# --------------------------------------------------------------------------- #
# Errors and output
# --------------------------------------------------------------------------- #

class LCError(Exception):
    """An error returned by the server, or a transport-level error."""


class SilentTimeout(LCError):
    """TCP connected but the server sent zero bytes — usually the app is not in the foreground."""


class ConnError(LCError):
    """Cannot connect: port not listening / address unreachable."""


def eprint(*a, **kw):
    print(*a, file=sys.stderr, **kw)


def human(n):
    for unit in ("B", "KiB", "MiB", "GiB", "TiB"):
        if n < 1024 or unit == "TiB":
            return "%.2f %s" % (n, unit) if unit != "B" else "%d B" % n
        n /= 1024.0


def human_time(sec):
    sec = int(max(0, sec))
    h, rem = divmod(sec, 3600)
    m, s = divmod(rem, 60)
    return ("%d:%02d:%02d" % (h, m, s)) if h else ("%d:%02d" % (m, s))


class Progress:
    """Single-line progress bar; silent when not a TTY or with --quiet."""

    def __init__(self, label, total, enabled=True):
        self.label = label
        self.total = total
        self.enabled = enabled and sys.stderr.isatty()
        self.t0 = time.time()
        self.last = 0.0
        self.done = 0

    def update(self, done):
        self.done = done
        if not self.enabled:
            return
        now = time.time()
        if now - self.last < 0.2 and done < self.total:
            return
        self.last = now
        el = max(now - self.t0, 1e-9)
        rate = done / el
        pct = (done * 100.0 / self.total) if self.total else 100.0
        eta = (self.total - done) / rate if rate > 0 and self.total else 0
        width = 24
        fill = int(width * pct / 100)
        bar = "#" * fill + "-" * (width - fill)
        sys.stderr.write("\r  %s [%s] %5.1f%%  %s/%s  %s/s  eta %s   " % (
            self.label, bar, pct, human(done), human(self.total),
            human(int(rate)), human_time(eta)))
        sys.stderr.flush()

    def finish(self):
        if not self.enabled:
            return
        el = max(time.time() - self.t0, 1e-9)
        sys.stderr.write("\r  %s done: %s in %s (%s/s)%s\n" % (
            self.label, human(self.done), human_time(el),
            human(int(self.done / el)), " " * 20))
        sys.stderr.flush()

    def clear(self):
        if not self.enabled:
            return
        sys.stderr.write("\r" + " " * 100 + "\r")
        sys.stderr.flush()


# --------------------------------------------------------------------------- #
# Client
# --------------------------------------------------------------------------- #

class LCClient:
    def __init__(self, host, port, token, timeout=60, quiet=False, debug=False):
        self.host = host
        self.port = int(port)
        self.token = token
        self.timeout = float(timeout)
        self.quiet = quiet
        self.debug = debug

    # -- low level --------------------------------------------------------- #

    def _conn(self, timeout=None):
        return http.client.HTTPConnection(
            self.host, self.port, timeout=timeout or self.timeout)

    @staticmethod
    def _q(path, query):
        """Build a query into a URL; '/' is left unencoded for readability, '+' must be encoded because the server treats it as a space."""
        url = path
        if query:
            pairs = []
            for k, v in query.items():
                if v is None:
                    continue
                if isinstance(v, bool):
                    v = "true" if v else "false"
                pairs.append("%s=%s" % (
                    urllib.parse.quote(str(k), safe=""),
                    urllib.parse.quote(str(v), safe="/")))
            url += "?" + "&".join(pairs)
        return url

    def _headers(self, extra=None, auth=True):
        h = {}
        if auth and self.token:
            h["Authorization"] = "Bearer " + self.token
        if extra:
            h.update(extra)
        return h

    def request(self, method, path, query=None, body=None, raw=False,
                timeout=None, auth=True, query_token=False):
        """Regular (non-streaming) request. Returns the parsed dict, or bytes when raw=True."""
        url = self._q(path, query)
        if query_token and self.token:
            url += ("&" if "?" in url else "?") + "token=" + \
                   urllib.parse.quote(self.token, safe="")
        if self.debug:
            eprint("[debug] %s %s" % (method, url))

        conn = self._conn(timeout)
        try:
            conn.putrequest(method, url)
            for k, v in self._headers(auth=auth).items():
                conn.putheader(k, v)
            if body is None:
                conn.endheaders()
            else:
                conn.putheader("Content-Type", "application/octet-stream")
                conn.putheader("Content-Length", str(len(body)))
                conn.endheaders()
                conn.send(body)
            try:
                resp = conn.getresponse()
            except (socket.timeout, TimeoutError) as exc:
                raise SilentTimeout(self._hint(exc))
            data = resp.read()
            status = resp.status
        except (ConnectionRefusedError, socket.gaierror, ConnectionResetError,
                BrokenPipeError, OSError) as exc:
            raise self._conn_error(exc)
        finally:
            conn.close()

        if not data:
            raise SilentTimeout(self._hint(None))
        if raw:
            if status != 200:
                raise LCError(self._extract_error(data) or "HTTP %d" % status)
            return data

        try:
            obj = json.loads(data.decode("utf-8"))
        except Exception:
            raise LCError("Non-JSON response (HTTP %d): %s" % (
                status, data[:200].decode("utf-8", "replace")))
        if not obj.get("ok", False):
            raise LCError(obj.get("error") or "HTTP %d" % status)
        return obj.get("data")

    @staticmethod
    def _extract_error(data):
        try:
            return json.loads(data.decode("utf-8")).get("error")
        except Exception:
            return None

    @staticmethod
    def _hint(exc):
        base = "Server sent no response / transfer interrupted"
        if exc:
            base += " (%s)" % exc
        return (base + "\n  Hint: TCP connects but no data comes back — LiveContainer is usually not in the foreground. "
                "Bring the app to the foreground and try again.")

    def _conn_error(self, exc):
        msg = str(exc) or exc.__class__.__name__
        return ConnError(
            "Cannot connect to %s:%s (%s)\n  Hint: port not listening / wrong address / device offline. "
            "Make sure LiveContainer is running in the foreground and the HTTP API is enabled."
            % (self.host, self.port, msg))

    # -- streaming --------------------------------------------------------- #

    def _send_head(self, conn, method, url, extra_headers=None, length=None):
        """Send the request line / headers, converting connection-type errors into ConnError."""
        try:
            conn.putrequest(method, url)
            for k, v in self._headers().items():
                conn.putheader(k, v)
            for k, v in (extra_headers or {}).items():
                conn.putheader(k, v)
            if length is not None:
                conn.putheader("Content-Length", str(length))
            conn.endheaders()
        except (ConnectionRefusedError, socket.gaierror, ConnectionResetError,
                BrokenPipeError, OSError) as exc:
            raise self._conn_error(exc)

    def stream_upload(self, local_path, vpath, overwrite=False, progress=True):
        """Stream-upload a local file to a virtual path. Always sends Content-Length, never chunked."""
        size = os.path.getsize(local_path)
        url = self._q("/api/v1/fs/upload",
                      {"path": vpath, "overwrite": "true" if overwrite else "false"})
        conn = self._conn(timeout=7200)
        try:
            self._send_head(conn, "POST", url,
                            {"Content-Type": "application/octet-stream"},
                            length=size)

            pg = Progress("upload", size, progress and not self.quiet)
            sent = 0
            try:
                with open(local_path, "rb") as f:
                    while True:
                        buf = f.read(CHUNK)
                        if not buf:
                            break
                        conn.send(buf)
                        sent += len(buf)
                        pg.update(sent)
            except (ConnectionResetError, BrokenPipeError, OSError) as exc:
                pg.clear()
                raise self._conn_error(exc)
            pg.finish()

            try:
                resp = conn.getresponse()
            except (socket.timeout, TimeoutError) as exc:
                pg.clear()
                raise SilentTimeout(self._hint(exc))
            except (ConnectionRefusedError, socket.gaierror,
                    ConnectionResetError, BrokenPipeError, OSError) as exc:
                pg.clear()
                raise self._conn_error(exc)
            data = resp.read()
            status = resp.status
            if sent != size:
                raise LCError("Unexpected local read size: %d != %d" % (sent, size))
            if not data:
                raise SilentTimeout(self._hint(None))
            obj = json.loads(data.decode("utf-8"))
            if not obj.get("ok"):
                raise LCError(obj.get("error") or "HTTP %d" % status)
            return obj.get("data")
        finally:
            conn.close()

    def stream_download(self, vpath, out_path=None, progress=True,
                        hash_md5=False, use_query_token=True):
        """
        Stream-download. With out_path None nothing is written to disk (only the md5 is computed / data discarded).
        Returns (bytes_received, md5hex_or_None).
        """
        # This endpoint is the only one that allows a query token, but request headers are preferred
        # (keeps the token out of URLs / browser history / logs). With use_query_token=True the query is used.
        query = {"path": vpath}
        if use_query_token and self.token:
            query["token"] = self.token
        url = self._q("/api/v1/fs/download", query)
        conn = self._conn(timeout=7200)
        h = hashlib.md5() if hash_md5 else None
        received = 0
        try:
            self._send_head(conn, "GET", url, length=None)
            try:
                resp = conn.getresponse()
            except (socket.timeout, TimeoutError) as exc:
                raise SilentTimeout(self._hint(exc))
            except (ConnectionRefusedError, socket.gaierror,
                    ConnectionResetError, BrokenPipeError, OSError) as exc:
                raise self._conn_error(exc)

            declared = resp.getheader("Content-Length")
            declared = int(declared) if declared and declared.isdigit() else 0

            if resp.status != 200:
                data = resp.read()
                raise LCError(self._extract_error(data) or "HTTP %d" % resp.status)

            pg = Progress("download", declared, progress and not self.quiet)
            out = open(out_path, "wb") if out_path else None
            try:
                while True:
                    buf = resp.read(CHUNK)
                    if not buf:
                        break
                    received += len(buf)
                    if out:
                        out.write(buf)
                    if h:
                        h.update(buf)
                    pg.update(received)
                pg.finish()
            finally:
                if out:
                    out.close()
            if declared and received != declared:
                raise LCError("Incomplete download: received %d / declared %d bytes" % (received, declared))
            return received, (h.hexdigest() if h else None)
        finally:
            conn.close()

    # -- convenience methods ----------------------------------------------- #

    def status(self):
        return self.request("GET", "/api/v1/status")

    def apps(self, include_hidden=False):
        return self.request("GET", "/api/v1/apps",
                            {"includeHidden": "true" if include_hidden else None})

    def list_dir(self, vpath):
        return self.request("GET", "/api/v1/fs/list", {"path": vpath})

    def delete(self, vpath):
        return self.request("DELETE", "/api/v1/fs/delete", {"path": vpath})

    def rename(self, src, dst, overwrite=False):
        body = json.dumps({"from": src, "to": dst,
                           "overwrite": bool(overwrite)}).encode("utf-8")
        url = self._q("/api/v1/fs/rename", None)
        conn = self._conn()
        try:
            self._send_head(conn, "POST", url, {"Content-Type": "application/json"},
                            length=len(body))
            conn.send(body)
            resp = conn.getresponse()
            data = resp.read()
        except (ConnectionRefusedError, socket.gaierror, ConnectionResetError,
                BrokenPipeError, socket.timeout, TimeoutError, OSError) as exc:
            raise self._conn_error(exc)
        finally:
            conn.close()
        if not data:
            raise SilentTimeout(self._hint(None))
        obj = json.loads(data.decode("utf-8"))
        if not obj.get("ok"):
            raise LCError(obj.get("error") or "HTTP %d" % resp.status)
        return obj.get("data")

    def find_app(self, bundle_id):
        for a in self.apps(include_hidden=True)["apps"]:
            if a["bundleIdentifier"] == bundle_id or \
               a["relativeBundlePath"] == bundle_id:
                return a
        return None

    def container_paths(self, bundle_id):
        """Return the list of container virtual paths for the app (not every app has a container)."""
        app = self.find_app(bundle_id)
        if not app:
            raise LCError("App not installed: %s" % bundle_id)
        out = []
        for fn in app.get("containers") or []:
            root = ("/shared/Data/Application/" if app.get("isShared")
                    else "/private/Data/Application/") + fn
            out.append({
                "folderName": fn,
                "root": root,
                "documents": posixpath.join(root, "Documents"),
                "library": posixpath.join(root, "Library"),
                "tmp": posixpath.join(root, "tmp"),
            })
        return out


# --------------------------------------------------------------------------- #
# CLI
# --------------------------------------------------------------------------- #

def load_config(args):
    cfg = {}
    if os.path.exists(CONFIG_PATH):
        try:
            with open(CONFIG_PATH, "r", encoding="utf-8") as f:
                cfg = json.load(f)
        except Exception as e:
            eprint("Warning: cannot read %s (%s)" % (CONFIG_PATH, e))
    host = args.host or os.environ.get("LC_HOST") or cfg.get("host")
    port = args.port or os.environ.get("LC_PORT") or cfg.get("port") or 8080
    token = args.token or os.environ.get("LC_TOKEN") or cfg.get("token")
    return host, port, token


def needs_token(args):
    return args.cmd in {
        "status", "apps", "ls", "container", "wait-container", "install",
        "uninstall", "upload", "download", "rm", "mv", "verify",
    }


def eprint_table(rows, headers):
    widths = [len(h) for h in headers]
    for r in rows:
        for i, c in enumerate(r):
            widths[i] = max(widths[i], len(str(c)))
    line = "  ".join(h.ljust(widths[i]) for i, h in enumerate(headers))
    print(line)
    print("  ".join("-" * w for w in widths))
    for r in rows:
        print("  ".join(str(c).ljust(widths[i]) for i, c in enumerate(r)))


def main():
    p = argparse.ArgumentParser(
        prog="lcapi",
        description="LiveContainer HTTP API client (streaming upload/download, supports >20GB files)",
        formatter_class=argparse.RawDescriptionHelpFormatter,
        epilog=__doc__.split("Usage examples:")[-1])
    p.add_argument("--host", help="device address, e.g. 192.168.2.4 (or LC_HOST)")
    p.add_argument("--port", type=int, help="port, default 8080 (or LC_PORT)")
    p.add_argument("--token", help="API token (or LC_TOKEN)")
    p.add_argument("--timeout", type=float, default=60, help="timeout in seconds for regular requests, default 60")
    p.add_argument("--json", action="store_true", help="output raw JSON (handy for piping)")
    p.add_argument("-q", "--quiet", action="store_true", help="hide the progress bar")
    p.add_argument("--debug", action="store_true", help="print the request line")
    p.add_argument("--version", action="version", version="lcapi " + __version__)

    sub = p.add_subparsers(dest="cmd", metavar="<command>")

    sub.add_parser("status", help="server and runtime environment status")

    sp = sub.add_parser("apps", help="list installed apps")
    sp.add_argument("--hidden", action="store_true", help="include hidden apps")

    sp = sub.add_parser("container", help="resolve an app's container paths (including Documents)")
    sp.add_argument("bundle_id")
    sp.add_argument("--documents-only", action="store_true", help="print only the Documents path")

    sp = sub.add_parser("wait-container", help="wait for the container to be created after the app's first launch (the API may briefly not respond meanwhile)")
    sp.add_argument("bundle_id")
    sp.add_argument("--timeout", type=float, default=600, help="maximum wait in seconds, default 600")
    sp.add_argument("--interval", type=float, default=5, help="polling interval in seconds, default 5")

    sp = sub.add_parser("ls", help="list a directory")
    sp.add_argument("path")

    sp = sub.add_parser("install", help="install an IPA (large files are streamed automatically)")
    sp.add_argument("ipa")
    sp.add_argument("--overwrite", action="store_true",
                    help="overwrite when the same Bundle ID already exists (keeps the existing container/settings)")

    sp = sub.add_parser("uninstall", help="uninstall an app")
    sp.add_argument("id", help="Bundle ID or relative bundle path")
    sp.add_argument("--keep-data", action="store_true", help="keep the data container and Keychain")
    sp.add_argument("--path", action="store_true", help="pass the id as relativeBundlePath")

    sp = sub.add_parser("upload", help="upload a local file to a virtual path (streamed)")
    sp.add_argument("local")
    sp.add_argument("vpath")
    sp.add_argument("--overwrite", action="store_true")

    sp = sub.add_parser("download", help="download a file from a virtual path (streamed)")
    sp.add_argument("vpath")
    sp.add_argument("-o", "--out", help="output file; if omitted the data is only hashed/discarded")
    sp.add_argument("--md5", action="store_true", help="also print the md5")

    sp = sub.add_parser("rm", help="delete a file or directory (directories recursively)")
    sp.add_argument("vpath")

    sp = sub.add_parser("mv", help="rename / move")
    sp.add_argument("src")
    sp.add_argument("dst")
    sp.add_argument("--overwrite", action="store_true")

    sp = sub.add_parser("verify", help="compare the md5 of a local file with the remote file")
    sp.add_argument("local")
    sp.add_argument("vpath")

    args = p.parse_args()
    if not args.cmd:
        p.print_help()
        return 2

    host, port, token = load_config(args)
    if not host:
        eprint("Error: --host not specified (and no LC_HOST / ~/.lcapi.json)")
        return 2
    if needs_token(args) and not token:
        eprint("Error: --token not specified (and no LC_TOKEN / ~/.lcapi.json)")
        return 2

    c = LCClient(host, port, token, timeout=args.timeout,
                 quiet=args.quiet, debug=args.debug)

    try:
        return dispatch(c, args)
    except SilentTimeout as e:
        eprint("Connection failed: %s" % e)
        return 4
    except ConnError as e:
        eprint("Connection failed: %s" % e)
        return 4
    except (ConnectionRefusedError, socket.gaierror, ConnectionResetError,
            BrokenPipeError, socket.timeout, TimeoutError) as e:
        eprint("Connection failed: %s" % c._conn_error(e))
        return 4
    except OSError as e:
        eprint("Network error: %s" % e)
        return 4
    except LCError as e:
        eprint("Error: %s" % e)
        return 1
    except KeyboardInterrupt:
        eprint("\nInterrupted")
        return 130


def dispatch(c, args):
    cmd = args.cmd

    if cmd == "status":
        d = c.status()
        if args.json:
            print(json.dumps(d, ensure_ascii=False, indent=2, sort_keys=True))
        else:
            for k in sorted(d):
                print("%-16s %s" % (k, d[k]))
        return 0

    if cmd == "apps":
        d = c.apps(include_hidden=args.hidden)
        if args.json:
            print(json.dumps(d, ensure_ascii=False, indent=2))
            return 0
        rows = [[a["displayName"], a["bundleIdentifier"], a["version"],
                 len(a.get("containers") or []),
                 "shared" if a.get("isShared") else "-",
                 "hidden" if a.get("isHidden") else "-",
                 "jit" if a.get("isJITNeeded") else "-"]
                for a in d["apps"]]
        eprint_table(rows, ["Name", "BundleID", "Version", "Ctr", "Shared", "Hidden", "JIT"])
        eprint("\n%d apps" % len(rows))
        return 0

    if cmd == "container":
        conts = c.container_paths(args.bundle_id)
        if not conts:
            eprint("Error: %s has no container yet (it is created after the app's first launch)"
                   "\n  Run first: lcapi wait-container %s" % (args.bundle_id, args.bundle_id))
            return 3
        if args.documents_only:
            for x in conts:
                print(x["documents"])
            return 0
        if args.json:
            print(json.dumps(conts, ensure_ascii=False, indent=2))
            return 0
        for x in conts:
            print("container %s" % x["folderName"])
            print("  root      %s" % x["root"])
            print("  Documents %s" % x["documents"])
            print("  Library   %s" % x["library"])
            print("  tmp       %s" % x["tmp"])
        return 0

    if cmd == "wait-container":
        t0 = time.time()
        errs = 0
        while time.time() - t0 < args.timeout:
            try:
                conts = c.container_paths(args.bundle_id)
                if conts:
                    print(conts[0]["documents"])
                    return 0
                errs = 0
            except SilentTimeout:
                # The API may briefly not respond while the app is in the background; ignore and keep waiting
                errs += 1
            except LCError as e:
                if "not installed" in str(e):
                    raise
            time.sleep(args.interval)
        eprint("Timed out: no container detected within %g seconds (API did not respond %d times)" % (args.timeout, errs))
        return 3

    if cmd == "ls":
        d = c.list_dir(args.path)
        if args.json:
            print(json.dumps(d, ensure_ascii=False, indent=2))
            return 0
        rows = []
        for i in d["items"]:
            kind = "DIR " if i["isDirectory"] else ("LINK" if i.get("isSymbolicLink") else "file")
            size = "" if i["isDirectory"] else human(i["size"])
            rows.append([kind, size, i["name"], i["virtualPath"]])
        eprint_table(rows, ["Type", "Size", "Name", "VirtualPath"])
        eprint("\n%d items" % len(rows))
        return 0

    if cmd == "install":
        size = os.path.getsize(args.ipa)
        eprint("Installing %s (%s)" % (os.path.basename(args.ipa), human(size)))
        if not c.quiet:
            eprint("Note: no output from the device during upload + unpack + signing is normal; do not interrupt")
        url = c._q("/api/v1/apps/install",
                   {"overwrite": "true" if args.overwrite else None})
        conn = c._conn(timeout=7200)
        try:
            c._send_head(conn, "POST", url,
                         {"Content-Type": "application/octet-stream"}, length=size)
            pg = Progress("install", size, not c.quiet)
            sent = 0
            try:
                with open(args.ipa, "rb") as f:
                    while True:
                        buf = f.read(CHUNK)
                        if not buf:
                            break
                        conn.send(buf)
                        sent += len(buf)
                        pg.update(sent)
            except (ConnectionResetError, BrokenPipeError, OSError) as exc:
                pg.clear()
                raise c._conn_error(exc)
            pg.finish()
            resp = conn.getresponse()
            data = resp.read()
        finally:
            conn.close()
        if not data:
            raise SilentTimeout(c._hint(None))
        obj = json.loads(data.decode("utf-8"))
        if not obj.get("ok"):
            raise LCError(obj.get("error") or "HTTP %d" % resp.status)
        d = obj.get("data") or {}
        print("Installed: %s (%s) v%s" % (d.get("displayName"),
                                      d.get("bundleIdentifier"), d.get("version")))
        if d.get("signWarning"):
            eprint("Warning: signing did not succeed -> %s" % d["signWarning"])
            eprint("  The package is in place but unsigned; it may not launch on the device.")
        print("Relative path: %s" % d.get("relativeBundlePath"))
        return 0

    if cmd == "uninstall":
        key = "relativeBundlePath" if args.path else "bundleId"
        body = json.dumps({key: args.id, "keepData": bool(args.keep_data)}).encode()
        conn = c._conn()
        try:
            c._send_head(conn, "POST", "/api/v1/apps/uninstall",
                         {"Content-Type": "application/json"}, length=len(body))
            conn.send(body)
            resp = conn.getresponse()
            data = resp.read()
        finally:
            conn.close()
        if not data:
            raise SilentTimeout(c._hint(None))
        obj = json.loads(data.decode("utf-8"))
        if not obj.get("ok"):
            raise LCError(obj.get("error") or "HTTP %d" % resp.status)
        print("Uninstalled: %s%s" % (args.id, " (data kept)" if args.keep_data else ""))
        return 0

    if cmd == "upload":
        size = os.path.getsize(args.local)
        eprint("Uploading %s (%s) -> %s" % (os.path.basename(args.local), human(size), args.vpath))
        d = c.stream_upload(args.local, args.vpath, args.overwrite, not args.quiet)
        if args.json:
            print(json.dumps(d, ensure_ascii=False, indent=2))
        else:
            print("Done: %s" % (d or {}).get("path", args.vpath))
        return 0

    if cmd == "download":
        n, md5 = c.stream_download(args.vpath, args.out, not args.quiet,
                                   hash_md5=args.md5 or not args.out)
        if args.json:
            print(json.dumps({"bytes": n, "md5": md5, "out": args.out}))
        else:
            print("Done: %s bytes (%s)%s" % (
                n, human(n), ("\nmd5: %s" % md5) if md5 else ""))
        return 0

    if cmd == "rm":
        c.delete(args.vpath)
        print("Deleted: %s" % args.vpath)
        return 0

    if cmd == "mv":
        c.rename(args.src, args.dst, args.overwrite)
        print("Moved: %s -> %s" % (args.src, args.dst))
        return 0

    if cmd == "verify":
        lsize = os.path.getsize(args.local)
        eprint("Verifying %s (%s)" % (os.path.basename(args.local), human(lsize)))
        h = hashlib.md5()
        pg = Progress("local", lsize, not c.quiet)
        read = 0
        with open(args.local, "rb") as f:
            while True:
                b = f.read(CHUNK)
                if not b:
                    break
                h.update(b)
                read += len(b)
                pg.update(read)
        pg.finish()
        lmd5 = h.hexdigest()

        n, rmd5 = c.stream_download(args.vpath, None, not c.quiet, hash_md5=True)
        print("local  md5 = %s  (%d bytes)" % (lmd5, lsize))
        print("remote md5 = %s  (%d bytes)" % (rmd5, n))
        if lmd5 == rmd5 and lsize == n:
            print("VERDICT: MATCH - file is intact")
            return 0
        print("VERDICT: MISMATCH - files differ!")
        return 5

    eprint("Unknown command: %s" % cmd)
    return 2


if __name__ == "__main__":
    sys.exit(main())
