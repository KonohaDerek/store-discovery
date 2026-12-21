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

FROM mcr.microsoft.com/dotnet/aspnet:11.0@sha256:529e320c926237e4e65460db697c580d8f83c0c573bb340e6846a7e8d46cb8bf AS runtime

WORKDIR /app
ENV ASPNETCORE_HTTP_PORTS=8080
EXPOSE 8080
COPY --from=build /app/publish .
USER $APP_UID
ENTRYPOINT ["dotnet", "StoreDiscovery.Api.dll"]
