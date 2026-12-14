# fake cryptominer worker (demo, harmless). CPU-bound SHA-256 hashing loop for a bounded time,
# no network mining protocol and no real pool/payout. Run disguised as "xmrig" via a renamed
# python3 copy (same masquerade trick as kworkerd). Usage: xmrig .xmrig.py [seconds]
import hashlib, os, sys, time
seconds = int(sys.argv[1]) if len(sys.argv) > 1 else 300
end = time.time() + seconds
data = os.urandom(64)
while time.time() < end:
    for _ in range(200000):
        data = hashlib.sha256(data).digest()
