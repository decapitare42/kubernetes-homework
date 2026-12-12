FROM python:3.12-slim

# Version shown by /api/info; override at build time: --build-arg APP_VERSION=2.0
ARG APP_VERSION=1.0

ENV PYTHONDONTWRITEBYTECODE=1 \
    PYTHONUNBUFFERED=1 \
    APP_VERSION=${APP_VERSION} \
    APP_MODE=server

WORKDIR /app

COPY requirements.txt .
RUN pip install --no-cache-dir -r requirements.txt

COPY app.py .

# Run as non-root
RUN useradd --create-home --uid 10001 appuser
USER 10001

EXPOSE 5000

# Same image for both components: APP_MODE=server | load-generator
CMD ["python", "app.py"]
