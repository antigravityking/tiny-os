FROM alpine:3.25

WORKDIR /workspace
COPY . /workspace
RUN chmod +x /workspace/build.sh

ENTRYPOINT ["/workspace/build.sh"]
