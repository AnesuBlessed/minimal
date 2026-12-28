// Qt Quick normally enumerates image plugins on the first local Image.
// Minimal's cache has known formats. Use a reader on the image worker and
// leave decoding of arbitrary user files to the ordinary Image loader.
#include <QFileInfo>
#include <QImageReader>
#include <QQmlEngine>
#include <QQmlExtensionPlugin>
#include <QQuickImageProvider>
#include <QStandardPaths>
#include <QUrl>

class CachedImages final : public QQuickImageProvider {
    const QString root = QStandardPaths::writableLocation(QStandardPaths::GenericCacheLocation)
        + "/minimal/";

public:
    CachedImages() : QQuickImageProvider(Image, ForceAsynchronousImageLoading) {}

    QImage requestImage(const QString &id, QSize *size, const QSize &requested) override {
        // The leading revision invalidates the QML cache after replacement.
        const auto path = QUrl::fromPercentEncoding(id.section('/', 1).toUtf8());
        const auto name = path.section('/', -1);
        if (name.isEmpty() || name == "." || name == ".." || name.contains(QChar::Null))
            return {};
        QByteArray format;
        if (path == "thumbs/" + name)
            format = "jpeg";  // The filename can retain the original extension.
        else if (path == "wall.launcher.png" || (path == "clipboard-thumbs/" + name && name.endsWith(".png")))
            format = "png";
        else
            return {};

        // Never wait on a pipe or traverse an unexpected cache entry.
        const QFileInfo file(root + path);
        if (file.isSymLink() || !file.isFile())
            return {};
        QImageReader reader(file.filePath(), format);
        const QSize original = reader.size();
        if (original.isEmpty())
            return {};
        if (size)
            *size = original;
        if (!requested.isEmpty()) {
            // PreserveAspectCrop needs enough pixels on both axes. Avoid
            // upscaling a small source or decoding a panorama at screen size.
            const QSize target = QSizeF(original).scaled(requested, Qt::KeepAspectRatioByExpanding).toSize();
            if (target.width() < original.width() && target.height() < original.height())
                reader.setScaledSize(target);
        }
        return reader.read();
    }
};

class ManagedImagesPlugin final : public QQmlExtensionPlugin {
    Q_OBJECT
    Q_PLUGIN_METADATA(IID QQmlExtensionInterface_iid)
public:
    void registerTypes(const char *uri) override {
        qmlRegisterModule(uri, 1, 0);
    }
    void initializeEngine(QQmlEngine *engine, const char *) override {
        engine->addImageProvider("minimal-cache", new CachedImages);
    }
};

#include "managed-images.moc"
