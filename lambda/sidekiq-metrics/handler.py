import json
import os
import socket
import ssl
import time

import boto3

DEFAULT_QUEUES = "default,push,pull,ingress,mailers,scheduler"


class RedisClient:
    def __init__(self, host, port, timeout=5):
        raw = socket.create_connection((host, port), timeout=timeout)
        context = ssl.create_default_context()
        self.sock = context.wrap_socket(raw, server_hostname=host)
        self.reader = self.sock.makefile("rb")

    def command(self, *args):
        parts = [b"*%d\r\n" % len(args)]
        for arg in args:
            data = arg if isinstance(arg, bytes) else str(arg).encode()
            parts.extend([b"$%d\r\n" % len(data), data, b"\r\n"])
        self.sock.sendall(b"".join(parts))
        return self._read()

    def _read(self):
        line = self.reader.readline()
        if not line:
            raise ConnectionError("connection closed by Redis")
        kind, payload = line[:1], line[1:-2]
        if kind == b"+":
            return payload.decode()
        if kind == b"-":
            raise RuntimeError(payload.decode())
        if kind == b":":
            return int(payload)
        if kind == b"$":
            length = int(payload)
            if length == -1:
                return None
            return self.reader.read(length + 2)[:-2]
        if kind == b"*":
            count = int(payload)
            if count == -1:
                return None
            return [self._read() for _ in range(count)]
        raise ValueError("unexpected RESP type %r" % kind)

    def close(self):
        try:
            self.reader.close()
        finally:
            self.sock.close()


def oldest_job_age(client, key, now):
    raw = client.command("LINDEX", key, -1)
    if not raw:
        return 0.0
    try:
        return max(0.0, now - float(json.loads(raw)["enqueued_at"]))
    except (ValueError, KeyError, TypeError):
        return 0.0


def handler(event, context):
    host = os.environ["REDIS_HOST"]
    port = int(os.environ.get("REDIS_PORT", "6379"))
    environment = os.environ["ENVIRONMENT"]
    namespace = os.environ.get("METRIC_NAMESPACE", "Mastodon/Sidekiq")
    queues = [q for q in os.environ.get("QUEUES", DEFAULT_QUEUES).split(",") if q]

    now = time.time()
    metrics = []
    client = RedisClient(host, port)
    try:
        for queue in queues:
            key = "queue:%s" % queue
            size = client.command("LLEN", key)
            latency = oldest_job_age(client, key, now) if size > 0 else 0.0
            dimensions = [
                {"Name": "Environment", "Value": environment},
                {"Name": "Queue", "Value": queue},
            ]
            metrics.append(
                {"MetricName": "QueueSize", "Dimensions": dimensions, "Value": float(size), "Unit": "Count"}
            )
            metrics.append(
                {"MetricName": "QueueLatency", "Dimensions": dimensions, "Value": latency, "Unit": "Seconds"}
            )
    finally:
        client.close()

    boto3.client("cloudwatch").put_metric_data(Namespace=namespace, MetricData=metrics)
    return {"queues": queues, "metrics": len(metrics)}
