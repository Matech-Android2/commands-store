#!/usr/bin/env bash
set -euo pipefail
export LC_ALL=C

fail() {
    printf 'Lỗi: %s\n' "$1" >&2
    exit 1
}

step=0
progress() {
    step=$((step + 1))
    printf '[%02d/05] %s\n' "$step" "$1"
}

case $# in
    0)
        {
            read -r -p 'Tên project: ' project_name &&
            read -r -p 'Thư mục chứa project (Enter để dùng thư mục hiện tại): ' output_parent
        } </dev/tty || fail 'Cần terminal hoặc truyền tên project qua đối số.'
        ;;
    1|2)
        project_name=$1
        output_parent=${2:-}
        ;;
    *)
        fail 'Cách dùng: make-project.sh [TênProject [thư-mục-chứa]]'
        ;;
esac

[[ $project_name =~ ^[A-Za-z][A-Za-z0-9]*$ ]] || fail 'Tên project phải bắt đầu bằng chữ và chỉ gồm chữ, số.'
project_segment=$(printf '%s' "$project_name" | tr '[:upper:]' '[:lower:]')
[[ ! $project_segment =~ ^(con|aux|nul|prn|com[0-9]|lpt[0-9])$ ]] || fail "Tên $project_name trùng tên dành riêng của Windows."
app_id=com.example.$project_segment
namespace=$app_id
keywords='abstract|as|assert|boolean|break|byte|case|catch|char|class|const|continue|default|do|double|else|enum|extends|false|final|finally|float|for|fun|goto|if|implements|import|in|instanceof|int|interface|is|long|native|new|null|object|package|private|protected|public|return|short|static|strictfp|super|switch|synchronized|this|throw|throws|transient|true|try|typealias|typeof|val|var|void|volatile|when|while'
if [[ $project_segment =~ ^($keywords)$ ]]; then
    namespace=${namespace}_
fi

repo=${PROJMAKER_TEMPLATE_REPO:-}
if [[ -z $repo ]]; then
    script_path=${BASH_SOURCE[0]:-}
    if [[ -n $script_path && -f $script_path ]]; then
        template=$(CDPATH= cd -- "$(dirname -- "$script_path")/.." && pwd -P)
    else
        # Chạy qua curl | bash từ commands-store: clone template private bằng SSH.
        repo=git@github.com:Matech-Android2/ProjMaker.git
    fi
fi

output_parent=${output_parent:-.}
case $output_parent in
    '~') output_parent=$HOME ;;
    '~/'*) output_parent=$HOME/${output_parent:2} ;;
esac
[[ /$output_parent/ != */../* ]] || fail 'Thư mục chứa không được có "..". Truyền đường dẫn đầy đủ.'
if [[ -n ${template:-} ]]; then
    # Kiểm tra trước mkdir để không tạo thư mục rác trong template; -ef so inode nên đúng cả khi khác hoa thường.
    dir=$output_parent
    [[ $dir == /* ]] || dir=$PWD/$dir
    while [[ ! -d $dir ]]; do dir=$(dirname -- "$dir"); done
    dir=$(CDPATH= cd -- "$dir" && pwd -P)
    while :; do
        [[ $dir -ef $template ]] && fail "Không tạo project bên trong template. Truyền thư mục chứa khác, ví dụ: $(dirname -- "$template")"
        [[ $dir == / ]] && break
        dir=$(dirname -- "$dir")
    done
fi
mkdir -p -- "$output_parent"
output_parent=$(CDPATH= cd -- "$output_parent" && pwd -P)
target=$output_parent/$project_name
[[ ! -e $target && ! -L $target ]] || fail "Đường dẫn đã tồn tại: $target"

progress 'Đang chuẩn bị template...'
stage=$(mktemp -d "$output_parent/.projmaker.XXXXXX")
trap 'rm -rf -- "$stage"' EXIT
if [[ -n $repo ]]; then
    template=$stage/template
    git clone --depth 1 -- "$repo" "$template"
fi

progress 'Đang sao chép mã nguồn và Gradle Wrapper...'
project=$stage/generated/$project_name
main=$project/app/src/main
mkdir -p -- "$project/app"

cp -R -- "$template"/{.gitignore,gradle,gradle.properties,gradlew,gradlew.bat} "$project/"
cp -R -- "$template/app/src" "$project/app/"
rm -f -- "$project"/app/src/{debug,release}/google-services.json
rm -rf -- "$project"/gradle/mt-sdks/{build,.gradle,.kotlin} "$project/gradle/gradle-daemon-jvm.properties"

progress 'Đang cập nhật tên project và application ID...'
[[ -d $main/java/com/example/androidbase ]] || fail 'Template thiếu package Kotlin gốc.'
for source_set in "$project/app/src/"*; do
    java_sources=$source_set/java
    [[ -d $java_sources/com/example/androidbase ]] || continue
    package_dir=$java_sources/${namespace//./\/}
    mv -- "$java_sources/com/example/androidbase" "$stage/base-package"
    rmdir -p -- "$java_sources/com/example" 2>/dev/null || true
    mkdir -p -- "$(dirname -- "$package_dir")"
    mv -- "$stage/base-package" "$package_dir"
done

while IFS= read -r -d '' source_file; do
    sed "s/com\.example\.androidbase/$namespace/g" "$source_file" > "$stage/source.kt"
    mv -- "$stage/source.kt" "$source_file"
done < <(find "$project/app/src" -type f -name '*.kt' -print0)

sed "s/AndroidBase/$project_name/g" "$template/settings.gradle.kts" > "$project/settings.gradle.kts"
sed "s/AndroidBase/$project_name/g" "$template/app/src/main/res/values/strings.xml" > "$main/res/values/strings.xml"
sed -e '/^<!-- template-only -->$/,/^<!-- end-template-only -->$/d' \
    -e "1s/^# .*/# $project_name/" \
    "$template/README.md" > "$project/README.md"
sed -e "s/namespace = \"com\.example\.androidbase\"/namespace = \"$namespace\"/" \
    -e "s/applicationId = \"com\.example\.androidbase\"/applicationId = \"$app_id\"/" \
    "$template/app/build.gradle.kts" > "$project/app/build.gradle.kts"

progress 'Đang đưa project vào thư mục đích...'
mv -n -- "$project" "$output_parent/"
[[ ! -d $project ]] || fail "Đường dẫn đã tồn tại: $target"

if [[ ${PROJMAKER_SKIP_OPEN:-} == 1 ]]; then
    progress 'Bỏ qua mở Android Studio.'
else
    progress 'Đang mở project trong Android Studio...'
    if [[ $OSTYPE != darwin* ]] || ! open -a 'Android Studio' "$target"; then
        printf 'Hãy mở thư mục project trong Android Studio theo đường dẫn bên dưới.\n' >&2
    fi
fi

printf 'Project: %s\nApplication ID: %s\nBuild debug: cd %q && ./gradlew :app:assembleDebug\n' "$target" "$app_id" "$target"
