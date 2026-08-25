#!/bin/sh
# UglyMesh Radio Auto-Detection & Configurator

. /usr/libexec/uglymesh/common.sh

detect_radios() {
    RADIO_2G=""
    RADIO_5G=""

    for dev in $(uci -q show wireless | grep '=wifi-device' | cut -d'.' -f2 | cut -d'=' -f1); do
        band=$(uci -q get wireless."${dev}".band)
        if [ "$band" = "2g" ] || [ "$band" = "2.4g" ]; then
            RADIO_2G="$dev"
        elif [ "$band" = "5g" ]; then
            RADIO_5G="$dev"
        else
            # Check channel range if band option is missing
            chan=$(uci -q get wireless."${dev}".channel)
            if [ -n "$chan" ] && [ "$chan" != "auto" ]; then
                if [ "$chan" -ge 1 ] && [ "$chan" -le 14 ]; then
                    RADIO_2G="$dev"
                elif [ "$chan" -ge 36 ] && [ "$chan" -le 177 ]; then
                    RADIO_5G="$dev"
                fi
            fi
        fi
    done

    # Fallback to radio0 / radio1 defaults if detection produced empty results
    if [ -z "$RADIO_2G" ]; then
        RADIO_2G="radio0"
    fi
    if [ -z "$RADIO_5G" ]; then
        RADIO_5G="radio1"
    fi

    log_info "Detected radios: 2.4GHz=${RADIO_2G}, 5GHz=${RADIO_5G}"
    echo "${RADIO_2G}:${RADIO_5G}"
}

if [ "$1" = "detect" ]; then
    detect_radios
    exit 0
fi
