FROM python:3.12-slim

ENV PYTHONDONTWRITEBYTECODE=1 PYTHONUNBUFFERED=1
WORKDIR /srv

COPY requirements.txt .
RUN pip install --no-cache-dir -r requirements.txt

COPY app ./app
RUN useradd --create-home mitha
USER mitha

EXPOSE 8000
# Um único processo (API + coletor MQTT + verificador): economiza memória na VM de 1 GB.
# --root-path /api: a API fica publicada em https://<domínio>/api (ver Caddyfile).
CMD ["uvicorn", "app.main:app", "--host", "0.0.0.0", "--port", "8000", "--workers", "1", "--root-path", "/api", "--proxy-headers", "--forwarded-allow-ips", "*"]
