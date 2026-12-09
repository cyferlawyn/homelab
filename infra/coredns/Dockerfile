# Spec 002 / T3: CoreDNS plus a shell and nslookup (for the healthcheck and test clients).
# Upstream's final stage is distroless (no shell), so the binary is copied into busybox.
FROM coredns/coredns:1.15.0@sha256:0a9d8c8ddf34347eb59aad9a8784f0710de88d6d112726d11d271f9bc6daca26 AS coredns

FROM busybox:1.37.0@sha256:a7dbc319b1438115a207e11930dc4bb3e643dcb3ec0bdd694bb36cd8fad289ec
COPY --from=coredns /coredns /tmp/coredns
# Rewrite the binary so it loses upstream's cap_net_bind_service file capability: with
# cap_drop ALL that capability makes exec fail. Port 53 is bound via the
# net.ipv4.ip_unprivileged_port_start sysctl set in compose.yaml instead.
RUN cat /tmp/coredns > /coredns && chmod 0755 /coredns && rm /tmp/coredns
USER 65532:65532
EXPOSE 53/udp 53/tcp 9153/tcp
ENTRYPOINT ["/coredns"]
