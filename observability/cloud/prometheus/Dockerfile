# Prometheus for the AWS stack: public image + baked config (Fargate cannot bind-mount files).
# Build with infra/terraform/scripts/build-push-images.sh, which stages this folder plus the ai-gateway alert rules
# ($GATEWAY_DIR/deploy/prometheus/rules/gateway.rules.yml) into a temporary context. Do not copy those rules into
# this repo: the ai-gateway repo owns them.
ARG PROMETHEUS_VERSION=v3.5.0
FROM prom/prometheus:${PROMETHEUS_VERSION}
COPY prometheus.yml /etc/prometheus/prometheus.yml
COPY rules/ /etc/prometheus/rules/
# Ephemeral TSDB: a session's metrics are not kept after the task stops.
CMD ["--config.file=/etc/prometheus/prometheus.yml", \
     "--storage.tsdb.path=/prometheus", \
     "--storage.tsdb.retention.time=1d"]
