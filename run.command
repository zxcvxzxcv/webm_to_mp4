#!/bin/zsh
set -u

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
INPUT_DIR="$SCRIPT_DIR/input"
OUTPUT_DIR="$SCRIPT_DIR/output"
mkdir -p "$INPUT_DIR" "$OUTPUT_DIR"

export PATH="/opt/homebrew/bin:/usr/local/bin:$PATH"

clear
echo "=============================================="
echo "       WebM → MP4 간편 변환기 (macOS)"
echo "=============================================="
echo ""

# 1. ffmpeg 확인
if ! command -v ffmpeg >/dev/null 2>&1; then
    echo "⚠️  ffmpeg가 설치되어 있지 않습니다."
    if command -v brew >/dev/null 2>&1; then
        printf "Homebrew로 지금 바로 ffmpeg를 설치할까요? [Y/n]: "
        read -r ans
        if [[ -z "$ans" || "$ans" =~ ^[Yy]$ ]]; then
            brew install ffmpeg || {
                echo "❌ ffmpeg 설치에 실패했습니다."
                read -r "?엔터를 눌러 종료..."
                exit 1
            }
        else
            echo "설치를 취소했습니다. 터미널에서 'brew install ffmpeg' 실행 후 다시 시도해 주세요."
            read -r "?엔터를 눌러 종료..."
            exit 1
        fi
    else
        echo "Homebrew가 필요합니다: https://brew.sh"
        read -r "?엔터를 눌러 종료..."
        exit 1
    fi
fi

# 2. 변환 대상 수집 함수
typeset -a TARGET_FILES
TARGET_FILES=()

collect_from_dir() {
    local dir="$1"
    while IFS= read -r -d '' f; do
        TARGET_FILES+=("$f")
    done < <(find "$dir" -maxdepth 2 -type f \( -iname "*.webm" \) -print0 | sort -z)
}

# 인자로 직접 전달된 경우
if (( $# > 0 )); then
    for arg in "$@"; do
        if [[ -d "$arg" ]]; then
            collect_from_dir "$arg"
        elif [[ -f "$arg" && "${arg:l}" == *.webm ]]; then
            TARGET_FILES+=("$arg")
        fi
    done
else
    # input 폴더에 파일이 있는지 확인
    typeset -a INPUT_FOUND
    INPUT_FOUND=()
    while IFS= read -r -d '' f; do
        INPUT_FOUND+=("$f")
    done < <(find "$INPUT_DIR" -maxdepth 2 -type f -iname "*.webm" -print0 | sort -z)

    echo "변환 방식을 선택하세요:"
    echo "  [1] 파일 또는 폴더를 이 창에 드래그해서 변환 (추천)"
    echo "  [2] input 폴더의 .webm 파일 일괄 변환 (현재 ${#INPUT_FOUND[@]}개 발견)"
    echo ""
    printf "선택 [기본 1]: "
    read -r mode
    mode="${mode:-1}"

    if [[ "$mode" == "2" ]]; then
        TARGET_FILES=("${INPUT_FOUND[@]}")
        if (( ${#TARGET_FILES[@]} == 0 )); then
            echo ""
            echo "📂 input 폴더에 .webm 파일이 없습니다."
            echo "   경로: $INPUT_DIR"
            open "$INPUT_DIR"
            echo "   input 폴더를 열었습니다. .webm 파일을 넣고 다시 실행해 주세요!"
            echo ""
            read -r "?엔터를 눌러 종료..."
            exit 0
        fi
    else
        echo ""
        echo "👉 변환할 .webm 파일(또는 폴더)을 이 터미널 창으로 드래그한 뒤 Enter를 누르세요."
        echo "   (여러 파일을 한꺼번에 드래그해도 됩니다)"
        printf "> "
        read -r raw_input

        # zsh shell word splitting으로 드래그된 경로(이스케이프/따옴표 포함) 안전 파싱
        eval "typeset -a DROPPED_PATHS=( $raw_input )" 2>/dev/null || DROPPED_PATHS=()

        for p in "${DROPPED_PATHS[@]}"; do
            if [[ -d "$p" ]]; then
                collect_from_dir "$p"
            elif [[ -f "$p" && "${p:l}" == *.webm ]]; then
                TARGET_FILES+=("$p")
            elif [[ -f "$p" ]]; then
                echo "⚠️  .webm 파일이 아니어서 건너뜁니다: $p"
            fi
        done
    fi
fi

if (( ${#TARGET_FILES[@]} == 0 )); then
    echo ""
    echo "❌ 변환할 .webm 파일을 찾지 못했습니다."
    read -r "?엔터를 눌러 종료..."
    exit 1
fi

echo ""
echo "변환 대상 (${#TARGET_FILES[@]}개):"
for f in "${TARGET_FILES[@]}"; do
    echo "  • $(basename "$f")"
done

echo ""
echo "화질/속도 프리셋을 선택하세요:"
echo "  [1] 고화질 표준 호환 H.264 (기본 · 아이폰/맥/윈도우/카톡 호환)"
echo "  [2] 초고속 변환 (Apple Silicon GPU 가속)"
echo "  [3] 저용량 압축 (파일 크기 절약)"
printf "선택 [기본 1]: "
read -r preset
preset="${preset:-1}"

typeset -a VIDEO_ARGS AUDIO_ARGS
case "$preset" in
    2)
        VIDEO_ARGS=(-c:v h264_videotoolbox -q:v 65 -pix_fmt yuv420p)
        AUDIO_ARGS=(-c:a aac -b:a 192k)
        ;;
    3)
        VIDEO_ARGS=(-c:v libx264 -preset medium -crf 26 -pix_fmt yuv420p)
        AUDIO_ARGS=(-c:a aac -b:a 128k)
        ;;
    *)
        VIDEO_ARGS=(-c:v libx264 -preset fast -crf 20 -pix_fmt yuv420p)
        AUDIO_ARGS=(-c:a aac -b:a 192k)
        ;;
esac

echo ""
echo "🚀 변환을 시작합니다..."
echo "----------------------------------------------"

SUCCESS=0
FAILED=0
LAST_OUT_DIR="$OUTPUT_DIR"

for src in "${TARGET_FILES[@]}"; do
    base="$(basename "$src")"
    stem="${base%.*}"

    # input 폴더에서 온 파일은 output 폴더로, 드래그한 파일은 같은 폴더(또는 output)에 저장
    if [[ "$src" == "$INPUT_DIR"/* ]]; then
        dest_dir="$OUTPUT_DIR"
    else
        dest_dir="$(dirname "$src")"
    fi
    LAST_OUT_DIR="$dest_dir"

    out="$dest_dir/${stem}.mp4"
    counter=1
    while [[ -e "$out" ]]; do
        out="$dest_dir/${stem}_${counter}.mp4"
        counter=$((counter + 1))
    done

    echo "▶ 변환 중: $base → $(basename "$out")"
    if ffmpeg -hide_banner -loglevel error -stats \
        -i "$src" \
        -vf "scale=trunc(iw/2)*2:trunc(ih/2)*2" \
        "${VIDEO_ARGS[@]}" \
        "${AUDIO_ARGS[@]}" \
        -movflags +faststart \
        "$out"; then
        echo "  ✅ 완료: $out"
        SUCCESS=$((SUCCESS + 1))
    else
        echo "  ❌ 실패: $base"
        FAILED=$((FAILED + 1))
    fi
done

echo "----------------------------------------------"
echo "🎉 작업 완료! 성공: ${SUCCESS}개 / 실패: ${FAILED}개"
echo ""

if (( SUCCESS > 0 )); then
    printf "변환된 파일이 있는 폴더를 Finder에서 열까요? [Y/n]: "
    read -r open_ans
    if [[ -z "$open_ans" || "$open_ans" =~ ^[Yy]$ ]]; then
        open "$LAST_OUT_DIR"
    fi
fi

read -r "?엔터를 눌러 창을 닫습니다..."
