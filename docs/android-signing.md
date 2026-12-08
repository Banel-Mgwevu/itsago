# Android release signing

The upload-key passwords are **not** in the repository. `android/app/build.gradle`
reads them from one of two places, in this order:

## 1. Local builds: `android/key.properties`

This file is git-ignored (`android/.gitignore` and the root `.gitignore`). Never commit it.

```properties
storeFile=C:/path/to/upload-keystore-new.jks
storePassword=...
keyAlias=...
keyPassword=...
```

- `storeFile` can be absolute, or relative to `android/app/`.
- Keep a backup of the keystore and these values somewhere safe outside the repo,
  such as a password manager. If the upload key is lost, Google Play has to reset it.

## 2. Codemagic (or other CI): environment variables

Codemagic currently builds **iOS only** (`codemagic.yaml`). To add an Android workflow:

1. Upload the keystore in **Team settings → Code signing identities → Android keystores**,
   with a reference name such as `itsago_upload`.
2. Reference it in the workflow:

   ```yaml
   environment:
     android_signing:
       - itsago_upload
   ```

Codemagic then sets these variables automatically, and Gradle reads them:

| Variable | Meaning |
|---|---|
| `CM_KEYSTORE_PATH` | Path to the decoded keystore file |
| `CM_KEYSTORE_PASSWORD` | Keystore (store) password |
| `CM_KEY_ALIAS` | Key alias |
| `CM_KEY_PASSWORD` | Key password |

On another CI system, set the same four variables as secrets.

## If neither is present

The build still works. Debug builds use the default debug key, and release builds are unsigned,
so Play won't accept them. Google Sign-In in debug builds may need the debug key's SHA-1
registered in Firebase.

## Verify a build

```
apksigner verify --print-certs build/app/outputs/flutter-apk/app-release.apk
```

The certificate's SHA-256 digest must match the upload certificate registered in Play Console.
