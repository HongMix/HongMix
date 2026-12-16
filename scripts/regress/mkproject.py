"""Writes a clean test project (record, local RTMP, NDI outputs) as last-session.bmix. Back up the operator's first."""
import json, os
from tlib import REG
S = os.path.join(os.environ.get("HONGMIX_FAKE_HOME") or os.path.expanduser("~"), "Library/Application Support/HongMix/last-session.bmix")  # fake home: QC copy
os.makedirs(os.path.dirname(S), exist_ok=True)
record = {"kind": "record", "name": "Regress REC", "recordFolder": REG + "/rec", "recordContainer": "mp4", "videoCodec": "h264", "videoKbps": 8000, "splitMinutes": 0}
stream = {"kind": "stream", "name": "Regress RTMP", "proto": "rtmp", "rtmpServer": "rtmp://127.0.0.1:1935/live", "streamKey": "test", "videoKbps": 4000}
ndi = {"kind": "ndi", "name": "Regress NDI", "ndiName": "HongMix Regress", "bus": 1}
proj = {"version": 4, "formatID": "1080p30", "inputs": [], "outputs": [record, stream, ndi]}
json.dump(proj, open(S, "w"))
print("written")
