# Arma version.json (ver .github/workflows/apk.yml): la APK más nueva y el sello de la
# última mejora de cada APK. Se guardan las 8 APK más recientes.
# Entrada: el version.json anterior (o {}). Variables: $apk (número) y $codigo (sello).
.apk = ([(.apk // 0), $apk] | max)
| .mejoras = ((.mejoras // {}) + {($apk | tostring): $codigo})
| .mejoras |= (to_entries | sort_by(.key | tonumber) | .[-8:] | from_entries)
