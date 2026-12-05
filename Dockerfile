FROM mcr.microsoft.com/dotnet/sdk:10.0@sha256:cf3f65c82e25016f002204a1940137934f5a368b4fa7084b6b744b08a4832eff AS build

WORKDIR /src
COPY global.json ./
COPY backend/StoreDiscovery.sln backend/Directory.Build.props backend/
COPY backend/src/StoreDiscovery.Api/StoreDiscovery.Api.csproj backend/src/StoreDiscovery.Api/packages.lock.json backend/src/StoreDiscovery.Api/
COPY backend/tests/StoreDiscovery.Api.Tests/StoreDiscovery.Api.Tests.csproj backend/tests/StoreDiscovery.Api.Tests/packages.lock.json backend/tests/StoreDiscovery.Api.Tests/
RUN dotnet restore backend/StoreDiscovery.sln --locked-mode

COPY backend/ backend/
RUN dotnet publish backend/src/StoreDiscovery.Api/StoreDiscovery.Api.csproj \
    --configuration Release \
    --output /app/publish \
    --no-restore \
    --no-self-contained

FROM mcr.microsoft.com/dotnet/aspnet:10.0@sha256:446dbac5f41166b69462c29c109999b5bfc893993c4fe112cfe4a25e953272c5 AS runtime

WORKDIR /app
ENV ASPNETCORE_HTTP_PORTS=8080
EXPOSE 8080
COPY --from=build /app/publish .
USER $APP_UID
ENTRYPOINT ["dotnet", "StoreDiscovery.Api.dll"]
