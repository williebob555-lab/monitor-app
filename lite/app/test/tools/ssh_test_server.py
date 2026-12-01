# Tiny SSH server for testing the app's terminal: accepts only the public
# keys in AUTH (one OpenSSH line each), user "wilson"; the shell echoes
# each line back as "echo: <line>". Writes its host public key to HOSTPUB.
import base64, socket, sys, threading, paramiko

port, auth_path, hostpub_path = int(sys.argv[1]), sys.argv[2], sys.argv[3]
host_key = paramiko.RSAKey.generate(2048)
open(hostpub_path, 'w').write(f'ssh-rsa {host_key.get_base64()} test-host\n')

class S(paramiko.ServerInterface):
    def __init__(self): self.ev = threading.Event()
    def check_channel_request(self, kind, chanid): return paramiko.OPEN_SUCCEEDED if kind == 'session' else paramiko.OPEN_FAILED_ADMINISTRATIVELY_PROHIBITED
    def get_allowed_auths(self, user): return 'publickey'
    def check_auth_publickey(self, user, key):
        if user != 'wilson': return paramiko.AUTH_FAILED
        for line in open(auth_path).read().splitlines():
            parts = line.split()
            blob = next((p for p in parts if p.startswith('AAAA')), None)
            if blob and base64.b64decode(blob) == key.asbytes(): return paramiko.AUTH_SUCCESSFUL
        return paramiko.AUTH_FAILED
    def check_channel_pty_request(self, *a): return True
    def check_channel_shell_request(self, ch): self.ev.set(); return True
    def check_channel_window_change_request(self, *a): return True

def handle(c):
    t = paramiko.Transport(c); t.add_server_key(host_key)
    s = S()
    try: t.start_server(server=s)
    except Exception: return
    ch = t.accept(20)
    if ch is None: return
    s.ev.wait(10)
    ch.send(b'ready\r\n')
    buf = b''
    while True:
        d = ch.recv(1024)
        if not d: break
        buf += d
        while b'\n' in buf or b'\r' in buf:
            i = min(x for x in (buf.find(b'\n'), buf.find(b'\r')) if x >= 0)
            line, buf = buf[:i], buf[i+1:]
            if line: ch.send(b'echo: ' + line + b'\r\n')

srv = socket.socket(); srv.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
srv.bind(('127.0.0.1', port)); srv.listen(5)
print('listening', flush=True)
while True:
    c, _ = srv.accept(); threading.Thread(target=handle, args=(c,), daemon=True).start()
