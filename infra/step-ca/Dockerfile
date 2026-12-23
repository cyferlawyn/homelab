# Spec 011 / T1: step-ca with a database directory the unprivileged `step` user can write.
# The upstream image has no /home/step/db, so a fresh named volume mounted there is created
# root-owned and step-ca (uid 1000, all capabilities dropped) cannot create its lock file. A new
# named volume copies owner and mode from the image directory on first mount, so creating it here
# removes the need for a root one-shot container. The base image is pinned by digest (constitution).
FROM smallstep/step-ca:0.31.0@sha256:6ff9152b060fda4002b866be24f483d2ec306e73ddcf5be7a6b0dea0c4da296a

# The image's default user is `step`, who owns /home/step: no chown and no root needed.
RUN mkdir -m 0700 /home/step/db
