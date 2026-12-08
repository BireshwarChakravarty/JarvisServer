"""A stand-in for Gemini Live, for the build's end-to-end check on GitHub's Mac.

It speaks the documented protocol: checks JARVIS's setup message, waits for real microphone audio,
"hears" a request, asks JARVIS to hand a job to its brain, waits for the result, then speaks a
reply (a short tone) with its transcript. Everything it sees goes to the log given on the command line.
"""
import asyncio, base64, json, math, struct, sys, time
import websockets

LOG = open(sys.argv[1], "a", buffering=1)
def log(*a): LOG.write(time.strftime("%H:%M:%S ") + " ".join(str(x) for x in a) + "\n")

def tone(seconds=0.6, rate=24000, hz=220.0):
    n = int(seconds * rate)
    return b"".join(struct.pack("<h", int(9000 * math.sin(2 * math.pi * hz * i / rate))) for i in range(n))

async def session(ws):
    setup = json.loads(await ws.recv()).get("setup")
    if not setup:
        log("FAIL first message was not setup"); return
    problems = []
    if setup.get("model") != "models/gemini-4-live": problems.append("model")
    if setup.get("generationConfig", {}).get("responseModalities") != ["AUDIO"]: problems.append("modalities")
    names = [f.get("name") for t in setup.get("tools", []) for f in t.get("functionDeclarations", [])]
    if "do_task" not in names: problems.append("do_task missing")
    if "slidingWindow" not in setup.get("contextWindowCompression", {}): problems.append("compression")
    if "sessionResumption" not in setup: problems.append("resumption")
    if "proactivity" in setup: problems.append("proactivity must not be sent")
    log("setup", "ok" if not problems else "FAIL " + ",".join(problems), "voice=" + str(setup.get("generationConfig", {}).get("speechConfig", {}).get("voiceConfig")))
    await ws.send(json.dumps({"setupComplete": {}}))
    await ws.send(json.dumps({"sessionResumptionUpdate": {"newHandle": "standin-1", "resumable": True}}))
    audio = 0
    asked = False
    async for raw in ws:
        m = json.loads(raw)
        if "realtimeInput" in m:
            ri = m["realtimeInput"]
            if "audio" in ri:
                if ri["audio"].get("mimeType") != "audio/pcm;rate=16000": log("FAIL audio mime", ri["audio"].get("mimeType"))
                audio += len(base64.b64decode(ri["audio"]["data"]))
                if audio >= 16000 * 2 * 2 and not asked:        # two seconds of real microphone audio
                    asked = True
                    log("audio received", audio, "bytes")
                    await ws.send(json.dumps({"serverContent": {"inputTranscription": {"text": "What time is it?"}}}))
                    await ws.send(json.dumps({"voiceActivity": {"type": "ACTIVITY_END"}}))
                    await ws.send(json.dumps({"toolCall": {"functionCalls": [{"id": "call-1", "name": "do_task", "args": {"request": "Tell me the time."}}]}}))
            elif "text" in ri:
                log("text", ri["text"])
        elif "toolResponse" in m:
            r = m["toolResponse"]["functionResponses"][0]
            log("toolResponse", r.get("id"), json.dumps(r.get("response")))
            pcm = tone()
            for i in range(0, len(pcm), 9600):
                await ws.send(json.dumps({"serverContent": {"modelTurn": {"parts": [{"inlineData": {"mimeType": "audio/pcm;rate=24000", "data": base64.b64encode(pcm[i:i+9600]).decode()}}]}}}))
            await ws.send(json.dumps({"serverContent": {"outputTranscription": {"text": "It is seventeen ten, sir."}, "generationComplete": True, "turnComplete": True}}))
            log("spoke")

async def guarded(ws):
    try:
        await session(ws)
    except websockets.ConnectionClosed:
        log("JARVIS closed the connection")

async def main():
    async with websockets.serve(guarded, "127.0.0.1", 8765, max_size=None):
        log("listening")
        await asyncio.Future()

asyncio.run(main())
