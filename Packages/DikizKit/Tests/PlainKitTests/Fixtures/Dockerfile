FROM swift:6.0 AS build
# build stage
WORKDIR /src
COPY . .
RUN swift build -c release

FROM ubuntu:24.04
COPY --from=build /src/.build/release/app /usr/local/bin/app
ENTRYPOINT ["app"]
