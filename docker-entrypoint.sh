#!/bin/bash
set -ef -o pipefail

# User: register the running UID through nss_wrapper when it has no passwd entry
if ! getent passwd "$(id -u)" > /dev/null; then
    export HOME=/tmp
    NSS_WRAPPER_DIR=$(mktemp -d)
    export NSS_WRAPPER_PASSWD="${NSS_WRAPPER_DIR}/passwd"
    export NSS_WRAPPER_GROUP="${NSS_WRAPPER_DIR}/group"

    cp /etc/passwd "${NSS_WRAPPER_PASSWD}"
    cp /etc/group "${NSS_WRAPPER_GROUP}"
    echo "geonetwork:x:$(id -u):$(id -g):Geonetwork:${HOME}:/sbin/nologin" >> "${NSS_WRAPPER_PASSWD}"

    if ! getent group "$(id -g)" > /dev/null; then
        echo "geonetwork:x:$(id -g):" >> "${NSS_WRAPPER_GROUP}"
    fi

    export LD_PRELOAD=libnss_wrapper.so
fi

# Filesystem
if [[ -d ${GEONETWORK_DATA_DIR} ]]; then
    if [[ ! -r ${GEONETWORK_DATA_DIR} || ! -w ${GEONETWORK_DATA_DIR} ]]; then
        echo "Data Directory not acessible by Geonetwork: ${GEONETWORK_DATA_DIR}"
        exit 1
    fi

    CATALINA_OPTS="${CATALINA_OPTS} -Dgeonetwork.dir=${GEONETWORK_DATA_DIR}"

    # Schema plugins: GeoNetwork copies the webapp schema_plugins to the data dir only when
    # config/schema_plugins does not exist there (first start). A data dir created by another
    # image (base -> INDE) or by an older build would keep its schemas, so they are synced from
    # the image on every start (40MB, well under a second). Schemas that exist only in the data
    # dir (added through the admin console) and files generated at runtime (compiled schematron)
    # are kept; files edited in the data dir that also exist in the image are overwritten.
    # Without the directory, GeoNetwork does the first copy itself. Nothing to sync when the data
    # dir is the webapp one (WEB-INF/data, the GeoNetwork default): -ef compares device and inode,
    # so other spellings of the same path (//, trailing /, .., symlinks) are also caught.
    # GEONETWORK_SYNC_SCHEMAS=false disables the sync
    SCHEMA_SRC="${CATALINA_HOME}/webapps/geonetwork/WEB-INF/data/config/schema_plugins"
    SCHEMA_DST="${GEONETWORK_DATA_DIR}/config/schema_plugins"

    # Case-insensitive, like GEONETWORK_DB_TYPE: false, False and FALSE disable the sync
    GEONETWORK_SYNC_SCHEMAS="${GEONETWORK_SYNC_SCHEMAS:-true}"

    if [[ ${GEONETWORK_SYNC_SCHEMAS,,} != "false" && -d ${SCHEMA_DST} && ! ${SCHEMA_SRC} -ef ${SCHEMA_DST} ]]; then
        # Same mask as the Tomcat process, so another UID in group 0 can overwrite them later
        umask "${UMASK:-0007}"

        if cp -R "${SCHEMA_SRC}/." "${SCHEMA_DST}/"; then
            echo "Schema plugins synced from the image to ${SCHEMA_DST}"
        else
            echo "WARNING: schema plugins not fully synced to ${SCHEMA_DST}; GeoNetwork starts with the schemas already there"
        fi

        # Files overwritten keep their old mode: give group 0 the owner bits where possible
        # (files of other UIDs are skipped)
        chmod -R g=u "${SCHEMA_DST}" 2> /dev/null || true
    fi
fi

if [[ -d ${GEONETWORK_LUCENE_DIR} ]]; then
    if [[ ! -r ${GEONETWORK_LUCENE_DIR} || ! -w ${GEONETWORK_LUCENE_DIR} ]]; then
        echo "Lucene Directory not acessible by Geonetwork: ${GEONETWORK_LUCENE_DIR}"
        exit 1
    fi

    CATALINA_OPTS="${CATALINA_OPTS} -Dgeonetwork.lucene.dir=${GEONETWORK_LUCENE_DIR}"
fi

# Database: nothing is written here. srv.xml and jdbc.properties read GEONETWORK_DB_* through
# Spring placeholders (see the Dockerfile); this block only validates and normalizes them
GEONETWORK_DB_TYPE="${GEONETWORK_DB_TYPE:-h2}"
GEONETWORK_DB_TYPE="${GEONETWORK_DB_TYPE,,}"

case "${GEONETWORK_DB_TYPE}" in
    h2)
        # The h2 file and its credentials come from jdbc.properties defaults
        unset GEONETWORK_DB_HOST GEONETWORK_DB_PORT GEONETWORK_DB_DATABASE \
              GEONETWORK_DB_USERNAME GEONETWORK_DB_PASSWORD GEONETWORK_DB_PASSWORD_FILE
        ;;
    postgres|postgis)
        # Password from a mounted secret file, if given
        if [[ -n ${GEONETWORK_DB_PASSWORD_FILE} ]]; then
            if [[ ! -r ${GEONETWORK_DB_PASSWORD_FILE} ]]; then
                echo "GEONETWORK_DB_PASSWORD_FILE not readable: ${GEONETWORK_DB_PASSWORD_FILE}"
                exit 1
            fi
            GEONETWORK_DB_PASSWORD="$(< "${GEONETWORK_DB_PASSWORD_FILE}")"
            export GEONETWORK_DB_PASSWORD
            unset GEONETWORK_DB_PASSWORD_FILE
        fi

        if [[ -z ${GEONETWORK_DB_DATABASE} ]]; then
            echo "GEONETWORK_DB_DATABASE is required when GEONETWORK_DB_TYPE=${GEONETWORK_DB_TYPE}"
            exit 1
        fi
        ;;
    *)
        echo "GEONETWORK_DB_TYPE incorrect: ${GEONETWORK_DB_TYPE}"
        echo "Possible values: h2, postgres, postgis"
        exit 1
        ;;
esac

export GEONETWORK_DB_TYPE CATALINA_OPTS

exec "$@"