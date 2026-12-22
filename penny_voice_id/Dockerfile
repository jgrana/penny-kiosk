# Debian (glibc), because sherpa-onnx has no musl wheels and Home Assistant's base images are Alpine.
FROM python:3.12-slim-bookworm

ENV PYTHONUNBUFFERED=1 PIP_NO_CACHE_DIR=1

COPY requirements.txt /app/requirements.txt
RUN pip install -r /app/requirements.txt

# The voice model is baked in and checked, so nothing is downloaded at run time.
RUN python -c "import hashlib,urllib.request as u; \
d=u.urlopen('https://github.com/k2-fsa/sherpa-onnx/releases/download/speaker-recongition-models/3dspeaker_speech_campplus_sv_zh_en_16k-common_advanced.onnx').read(); \
assert hashlib.sha256(d).hexdigest()=='53cab20ba8f2eb2f6e2d89ecc18e88ef3222169b61b4419cbc13666744a4574b', 'voice model checksum'; \
open('/app/model.onnx','wb').write(d)"

COPY penny_voice_id /app/penny_voice_id
WORKDIR /app
EXPOSE 10351
ENTRYPOINT ["python", "-m", "penny_voice_id"]
