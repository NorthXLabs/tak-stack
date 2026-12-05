# Apache Ignite server nodes for the TAK Server cluster.
#
# Upstream's cluster builds its own Ignite image too. Four things matter:
#   - Java 17: TAK Server's ignite-extensions jar is built for it, and Apache's
#     own Ignite images run Java 11, so we build on the TAK Server image.
#   - The Calcite SQL engine: TAK Server 5.8 nodes use it, so the servers must
#     have it on the classpath.
#   - TAK Server's ignite-extensions jar: SQL helper functions its caches call.
#   - Ignite's Kubernetes module, so that on Kubernetes the servers find each
#     other through the Kubernetes API (kubernetes/takserver-cluster).
ARG TAK_VERSION
FROM tak-stack/takserver:${TAK_VERSION}
USER root
# Ignite 2.18.0 matches the ignite-core jar inside TAK Server 5.8.
ARG IGNITE_VERSION=2.18.0
ARG IGNITE_SHA512=f1eba2c899e3aa4a3f50f9db9da1342ce6a0009de8e1fb2c9e751cb84346a764fe2385e2753eac1a90e500ff1a7fd531ea1b0251072ba7b57373b63b829a68bd
RUN curl -fsSLo /tmp/ignite.zip "https://archive.apache.org/dist/ignite/${IGNITE_VERSION}/apache-ignite-${IGNITE_VERSION}-bin.zip" \
    && echo "${IGNITE_SHA512}  /tmp/ignite.zip" | sha512sum -c - \
    && unzip -q /tmp/ignite.zip -d /opt \
    && mv "/opt/apache-ignite-${IGNITE_VERSION}-bin" /opt/ignite \
    && rm /tmp/ignite.zip \
    && cp -r /opt/ignite/libs/optional/ignite-calcite/* /opt/ignite/libs/ \
    && cp -r /opt/ignite/libs/optional/ignite-kubernetes/* /opt/ignite/libs/ \
    && cp /opt/tak/ignite-extensions-*.jar /opt/ignite/libs/ignite-extensions.jar
COPY ignite-config.xml /opt/ignite/config/takserver.xml
ENV IGNITE_HOME=/opt/ignite
HEALTHCHECK --start-period=30s --interval=10s CMD bash -c '</dev/tcp/localhost/47500' || exit 1
ENTRYPOINT ["/opt/ignite/bin/ignite.sh", "/opt/ignite/config/takserver.xml"]
