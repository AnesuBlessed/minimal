// Qt Quick normally enumerates image plugins on the first local Image.
// Read only Minimal's generated assets and the already published wallpaper
// still on the image worker. The provider accepts no external filenames.
#include <QDir>
#include <QFile>
#include <QFileInfo>
#include <QImageReader>
#include <QQmlEngine>
#include <QQmlExtensionPlugin>
#include <QQuickImageProvider>
#include <QStandardPaths>
#include <QUrl>
#ifdef MINIMAL_HAVE_UDEV
#include <QSocketNotifier>
#include <libudev.h>
#include <memory>
#endif

class CachedImages final : public QQuickImageProvider {
    const QString root = QStandardPaths::writableLocation(QStandardPaths::GenericCacheLocation)
        + "/minimal/";

    static QString currentStill() {
        QString state = qEnvironmentVariable("XDG_STATE_HOME");
        if (state.isEmpty())
            state = QDir::homePath() + "/.local/state";
        QFile marker(state + "/minimal/current_wallpaper_image");
        if (!QFileInfo(marker).isFile() || !marker.open(QIODevice::ReadOnly))
            return {};
        const QString path = QString::fromUtf8(marker.read(4096)).trimmed();
        if (!marker.atEnd() || !QDir::isAbsolutePath(path) || path.contains(QChar::Null))
            return {};
        return path;
    }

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
        else if (path != "current")
            return {};

        // Only the published wallpaper may point through a user symlink.
        const QFileInfo file(path == "current" ? currentStill() : root + path);
        if (!file.isFile() || (path != "current" && file.isSymLink()))
            return {};
        QFile source(file.filePath());
        if (!source.open(QIODevice::ReadOnly))
            return {};
        if (format.isEmpty()) {
            // A wallpaper's suffix can be stale. Sniff only the three
            // formats published by the native renderer on this same fd.
            const auto header = source.peek(12);
            if (header.startsWith("\xff\xd8\xff"))
                format = "jpeg";
            else if (header.startsWith("\x89PNG\r\n\x1a\n"))
                format = "png";
            else if (header.startsWith("RIFF") && header.mid(8, 4) == "WEBP")
                format = "webp";
        }
        QImageReader reader(&source, format);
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

// Each subscription has its own filter and lifetime. The notifier and
// socket belong to the existing Qt event loop. No timer or worker thread.
class DeviceListener : public QObject {
    Q_OBJECT
#ifdef MINIMAL_HAVE_UDEV
    std::unique_ptr<udev, decltype(&udev_unref)> context{udev_new(), udev_unref};
    std::unique_ptr<udev_monitor, decltype(&udev_monitor_unref)> monitor{nullptr, udev_monitor_unref};
    std::unique_ptr<QSocketNotifier> notifier;
#endif

public:
    Q_INVOKABLE bool listen(bool usb) {
#ifdef MINIMAL_HAVE_UDEV
        if (!context || monitor)
            return false;
        // Use the early kernel event for brightness and the processed USB
        // event for sounds, one per USB device.
        monitor.reset(udev_monitor_new_from_netlink(context.get(), usb ? "udev" : "kernel"));
        if (!monitor || udev_monitor_filter_add_match_subsystem_devtype(
                monitor.get(), usb ? "usb" : "backlight", usb ? "usb_device" : nullptr) < 0
            || udev_monitor_enable_receiving(monitor.get()) < 0)
            return false;
        const int fd = udev_monitor_get_fd(monitor.get());
        if (fd < 0)
            return false;
        notifier = std::make_unique<QSocketNotifier>(fd, QSocketNotifier::Read);
        connect(notifier.get(), &QSocketNotifier::activated, this, [this, usb] {
            auto *device = udev_monitor_receive_device(monitor.get());
            if (!device)
                return;
            const QByteArray action(udev_device_get_action(device));
            udev_device_unref(device);
            if (usb ? (action == "add" || action == "remove") : action == "change")
                emit received(QString::fromLatin1(action));
        });
        return true;
#else
        Q_UNUSED(usb)
        return false;
#endif
    }

signals:
    void received(const QString &action);
};

class MinimalQuickPlugin final : public QQmlExtensionPlugin {
    Q_OBJECT
    Q_PLUGIN_METADATA(IID QQmlExtensionInterface_iid)
public:
    void registerTypes(const char *uri) override {
        qmlRegisterType<DeviceListener>(uri, 1, 0, "DeviceListener");
    }
    void initializeEngine(QQmlEngine *engine, const char *) override {
        engine->addImageProvider("minimal-cache", new CachedImages);
    }
};

#include "minimal-quick.moc"
