#include "psnaccountid.h"
#include "jsonrequester.h"

#include <qjsonobject.h>
#include <QObject>
#include <QDebug>

#include <chiaki/random.h>

QString PSNAuth::GenerateDeviceUid()
{
    uint8_t random_bytes[DEVICE_UID_RANDOM_BYTES];
    if(chiaki_random_bytes_crypt(random_bytes, sizeof(random_bytes)) != CHIAKI_ERR_SUCCESS)
        return QString();
    QString uid = QString::fromLatin1(DEVICE_UID_PREFIX)
        + QString::fromLatin1(QByteArray(reinterpret_cast<const char *>(random_bytes), sizeof(random_bytes)).toHex());
    Q_ASSERT(static_cast<size_t>(uid.size()) + 1 == DEVICE_UID_STR_SIZE);
    return uid;
}

PSNAccountID::PSNAccountID(Settings *settings, QObject *parent)
    : QObject(parent)
    , settings(settings)
{
    basicAuthHeader = JsonRequester::generateBasicAuthHeader(PSNAuth::CLIENT_ID, PSNAuth::CLIENT_SECRET);
}

void PSNAccountID::GetPsnAccountId(QString redirectCode) {
    QString body = QString("grant_type=authorization_code&code=%1&scope=psn:clientapp referenceDataService:countryConfig.read pushNotification:webSocket.desktop.connect sessionManager:remotePlaySession.system.update&redirect_uri=https://remoteplay.dl.playstation.net/remoteplay/redirect&").arg(redirectCode);
    JsonRequester* requester = new JsonRequester(this);
    connect(requester, &JsonRequester::requestFinished, this, &PSNAccountID::handleAccessTokenResponse);
    connect(requester, &JsonRequester::requestError, this, &PSNAccountID::handleErrorResponse);
    requester->makePostRequest(PSNAuth::TOKEN_URL, basicAuthHeader, "application/x-www-form-urlencoded", std::move(body));
}

void PSNAccountID::handleAccessTokenResponse(const QString& url, const QJsonDocument& jsonDocument) {
    QJsonObject object = jsonDocument.object();
    QString access_token = object.value("access_token").toString();

    QString accountInfoUrl = QString("%1/%2").arg(PSNAuth::TOKEN_URL).arg(access_token);
    JsonRequester* requester = new JsonRequester(this);
    connect(requester, &JsonRequester::requestFinished, this, &PSNAccountID::handUserIDResponse);
    connect(requester, &JsonRequester::requestError, this, &PSNAccountID::handleErrorResponse);
    requester->makeGetRequest(accountInfoUrl, basicAuthHeader, "application/json");
}

void PSNAccountID::handUserIDResponse(const QString& url, const QJsonDocument& jsonDocument) {
    QJsonObject object = jsonDocument.object();
    QString user_id = object.value("user_id").toString();
    QByteArray byte_representation = to_bytes_little_endian(std::stoll(user_id.toStdString()), 8);
    settings->SetPsnAccountId(byte_representation.toBase64());
    emit AccountIDResponse(byte_representation.toBase64());
    emit Finished();
}

void PSNAccountID::handleErrorResponse(const QString& url, const QString& error, const QNetworkReply::NetworkError& err) {
    emit AccountIDError(url, error);
    emit Finished();
}
