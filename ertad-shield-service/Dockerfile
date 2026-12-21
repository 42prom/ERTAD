FROM python:3.11-slim@sha256:d1e9ca7c4e78d1e8ecadb5d44bfc8e956e7a65b659a9950f569f243d72b326d0

ENV PYTHONDONTWRITEBYTECODE=1 \
    PYTHONUNBUFFERED=1 \
    PIP_DISABLE_PIP_VERSION_CHECK=1

WORKDIR /app

COPY requirements.lock /app/requirements.lock
RUN pip install --no-cache-dir -r requirements.lock

RUN groupadd --system --gid 10001 ertad \
    && useradd --system --uid 10001 --gid ertad --no-create-home ertad

COPY --chown=ertad:ertad . /app

USER 10001:10001

EXPOSE 18080

CMD ["uvicorn", "main:app", "--host", "0.0.0.0", "--port", "18080"]
