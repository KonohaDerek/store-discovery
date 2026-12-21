FROM mcr.microsoft.com/dotnet/sdk:11.0@sha256:df45bb838cf806ad4436aac1bf2246187824dd6b87c7c6d08b35238a33a57112 AS build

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
