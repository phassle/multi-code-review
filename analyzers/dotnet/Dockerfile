# Build context: analyzers/
# Two SDKs side by side, so repos targeting .NET 10 and .NET 11 both build:
# the newest SDK runs (unless the repo's global.json picks one) and each SDK
# brings its own targeting packs and runtime. Bands should match the ones that
# ran `dotnet restore` on the host (other packs come from the mounted NuGet folder).
ARG DOTNET_SDK=11.0.100-alpine3.24
ARG DOTNET_SDK_PREVIOUS=10.0.302-alpine3.24
FROM mcr.microsoft.com/dotnet/sdk:${DOTNET_SDK_PREVIOUS} AS previous

FROM mcr.microsoft.com/dotnet/sdk:${DOTNET_SDK}
COPY --from=previous /usr/share/dotnet/sdk/ /usr/share/dotnet/sdk/
COPY --from=previous /usr/share/dotnet/shared/ /usr/share/dotnet/shared/
COPY --from=previous /usr/share/dotnet/packs/ /usr/share/dotnet/packs/
COPY --from=previous /usr/share/dotnet/host/fxr/ /usr/share/dotnet/host/fxr/
COPY --from=previous /usr/share/dotnet/sdk-manifests/ /usr/share/dotnet/sdk-manifests/
RUN apk add --no-cache nodejs && dotnet --list-sdks
WORKDIR /opt/mcr
COPY _kit/serve.mjs ./_kit/
COPY dotnet/adapter.mjs dotnet/mcr.props ./dotnet/
ENV HOME=/tmp DOTNET_CLI_HOME=/tmp DOTNET_NOLOGO=1 DOTNET_CLI_TELEMETRY_OPTOUT=1 \
    DOTNET_SKIP_FIRST_TIME_EXPERIENCE=1 DOTNET_GENERATE_ASPNET_CERTIFICATE=false \
    DOTNET_CLI_WORKLOAD_UPDATE_NOTIFY_DISABLE=1 DOTNET_ADD_GLOBAL_TOOLS_TO_PATH=false \
    MSBUILDDISABLENODEREUSE=1 NUGET_PACKAGES=/nuget/packages
USER 1000
EXPOSE 8080
ENTRYPOINT ["node", "/opt/mcr/dotnet/adapter.mjs"]
