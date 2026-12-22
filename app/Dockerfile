FROM python:3.13-slim

# Security fixes released since the base image was built.
RUN apt-get update && apt-get upgrade -y && rm -rf /var/lib/apt/lists/*

WORKDIR /app
COPY requirements.txt .
RUN pip install --no-cache-dir -r requirements.txt \
    && pip uninstall -y pip
COPY payments payments

USER 10001:10001
EXPOSE 8080
# One worker keeps the Prometheus counters in one process. Kubernetes adds replicas.
CMD ["gunicorn", "--bind=0.0.0.0:8080", "--workers=1", "--threads=8", "--graceful-timeout=10", "--worker-tmp-dir=/tmp", "--no-control-socket", "payments.api:create_app()"]
