import Foundation

private func words(_ s: String) -> Set<String> {
    Set(s.split(separator: " ").map(String.init))
}

private let dollar = u16("$")[0]
private let dash = u16("-")[0]
private let at = u16("@")[0]
private let hash = u16("#")[0]
private let bang = u16("!")[0]
private let question = u16("?")[0]

extension Languages {

    // swiftlint:disable:next function_body_length
    static func buildAll() -> [Language] {
        var out: [Language] = []

        // MARK: Swift
        var swift = Language(id: "swift", name: "Swift", extensions: ["swift"])
        swift.lineComments = [u16("//")]
        swift.docLineComment = u16("///")
        swift.blockOpen = u16("/*"); swift.blockClose = u16("*/"); swift.blockNested = true
        swift.quotes = u16("\"")
        swift.multiStrings = [MultiString("\"\"\"")]
        swift.attributeSigils = [at]
        swift.preprocessorSigil = hash
        swift.capitalizedAreTypes = true
        swift.keywords = words("""
        associatedtype class deinit enum extension fileprivate func import init inout internal let open \
        operator private precedencegroup protocol public rethrows static struct subscript typealias var \
        break case catch continue default defer do else fallthrough for guard if in repeat return throw \
        switch where while as await try throws is some any actor async nonisolated isolated borrowing \
        consuming each macro package weak unowned lazy final override required convenience mutating \
        nonmutating indirect dynamic optional infix prefix postfix associativity precedence left right none \
        get set willSet didSet init? super self Self
        """)
        swift.types = words("""
        Int Int8 Int16 Int32 Int64 UInt UInt8 UInt16 UInt32 UInt64 Float Double Bool String Character \
        Array Dictionary Set Optional Result Range ClosedRange Data Date URL UUID Error Never Void Any \
        AnyObject Sequence Collection Codable Encodable Decodable Equatable Hashable Comparable Identifiable \
        Sendable Task Actor CGFloat CGRect CGPoint CGSize NSRange
        """)
        swift.constants = words("true false nil")
        out.append(swift)

        // MARK: Python
        var python = Language(id: "python", name: "Python",
                              extensions: ["py", "pyi", "pyw"],
                              filenames: ["SConstruct", "wscript"])
        python.lineComments = [u16("#")]
        python.quotes = u16("\"'")
        python.multiStrings = [MultiString("\"\"\""), MultiString("'''")]
        python.attributeSigils = [at]
        python.colonOpensBlock = true
        python.keywords = words("""
        and as assert async await break class continue def del elif else except finally for from global \
        if import in is lambda nonlocal not or pass raise return try while with yield match case type
        """)
        python.types = words("""
        int float complex bool str bytes bytearray list tuple dict set frozenset object type \
        Any Optional Union Callable Iterable Iterator Sequence Mapping List Dict Tuple Set \
        Exception BaseException ValueError TypeError KeyError IndexError RuntimeError StopIteration
        """)
        python.constants = words("True False None NotImplemented Ellipsis __name__ __main__ self cls")
        out.append(python)

        // MARK: JavaScript
        var js = Language(id: "javascript", name: "JavaScript",
                          extensions: ["js", "mjs", "cjs", "jsx"])
        js.lineComments = [u16("//")]
        js.blockOpen = u16("/*"); js.blockClose = u16("*/")
        js.quotes = u16("\"'")
        js.multiStrings = [MultiString("`")]
        js.identifierExtras = [dollar]
        js.capitalizedAreTypes = true
        js.identBeforeColonIsProperty = true
        js.keywords = words("""
        async await break case catch class const continue debugger default delete do else export extends \
        finally for from function get if import in instanceof let new of return set static super switch \
        this throw try typeof var void while with yield as
        """)
        js.types = words("""
        Array Object String Number Boolean Symbol BigInt Function Promise Map Set WeakMap WeakSet Date \
        RegExp Error TypeError RangeError JSON Math Reflect Proxy ArrayBuffer Uint8Array Int32Array \
        Float64Array console window document globalThis
        """)
        js.constants = words("true false null undefined NaN Infinity")
        out.append(js)

        // MARK: TypeScript
        var ts = js
        ts.id = "typescript"
        ts.name = "TypeScript"
        ts.extensions = ["ts", "tsx", "mts", "cts"]
        ts.keywords.formUnion(words("""
        abstract any as asserts declare enum implements infer interface is keyof namespace never \
        override private protected public readonly require satisfies type unique unknown
        """))
        ts.types.formUnion(words("string number boolean object symbol bigint void never unknown Record Partial Readonly Pick Omit"))
        out.append(ts)

        // MARK: JSON
        var json = Language(id: "json", name: "JSON",
                            extensions: ["json", "jsonc", "json5"],
                            filenames: [".babelrc", ".eslintrc", ".prettierrc"])
        json.lineComments = [u16("//")]
        json.blockOpen = u16("/*"); json.blockClose = u16("*/")
        json.quotes = u16("\"")
        json.constants = words("true false null")
        json.stringBeforeColonIsProperty = true
        out.append(json)

        // MARK: Rust
        var rust = Language(id: "rust", name: "Rust", extensions: ["rs"])
        rust.lineComments = [u16("//")]
        rust.docLineComment = u16("///")
        rust.blockOpen = u16("/*"); rust.blockClose = u16("*/"); rust.blockNested = true
        rust.quotes = u16("\"'")
        rust.attributeSigils = [hash]
        rust.capitalizedAreTypes = true
        rust.keywords = words("""
        as async await break const continue crate dyn else enum extern fn for if impl in let loop match \
        mod move mut pub ref return self Self static struct super trait type unsafe use where while \
        union macro_rules
        """)
        rust.types = words("""
        i8 i16 i32 i64 i128 isize u8 u16 u32 u64 u128 usize f32 f64 bool char str String Vec Box Option \
        Result HashMap HashSet BTreeMap Rc Arc RefCell Cell Mutex RwLock Iterator Into From Default Clone \
        Copy Debug Display Send Sync Sized Drop Fn FnMut FnOnce
        """)
        rust.constants = words("true false None Some Ok Err")
        out.append(rust)

        // MARK: Go
        var go = Language(id: "go", name: "Go", extensions: ["go"])
        go.lineComments = [u16("//")]
        go.blockOpen = u16("/*"); go.blockClose = u16("*/")
        go.quotes = u16("\"'")
        go.multiStrings = [MultiString("`", escapes: false)]
        go.capitalizedAreTypes = true
        go.indentUnit = "\t"
        go.keywords = words("""
        break case chan const continue default defer else fallthrough for func go goto if import \
        interface map package range return select struct switch type var
        """)
        go.types = words("""
        bool byte complex64 complex128 error float32 float64 int int8 int16 int32 int64 rune string \
        uint uint8 uint16 uint32 uint64 uintptr any comparable
        """)
        go.constants = words("true false iota nil")
        out.append(go)

        // MARK: C / C++ / Objective-C
        var c = Language(id: "c", name: "C", extensions: ["c", "h"])
        c.lineComments = [u16("//")]
        c.blockOpen = u16("/*"); c.blockClose = u16("*/")
        c.quotes = u16("\"'")
        c.preprocessorSigil = hash
        c.keywords = words("""
        auto break case const continue default do else enum extern for goto if inline register restrict \
        return sizeof static struct switch typedef union volatile while _Bool _Atomic _Static_assert
        """)
        c.types = words("""
        char double float int long short signed unsigned void size_t ssize_t ptrdiff_t int8_t int16_t \
        int32_t int64_t uint8_t uint16_t uint32_t uint64_t bool FILE
        """)
        c.constants = words("NULL true false")
        out.append(c)

        var cpp = c
        cpp.id = "cpp"
        cpp.name = "C++"
        cpp.extensions = ["cc", "cpp", "cxx", "hpp", "hh", "hxx", "ipp", "c++"]
        cpp.capitalizedAreTypes = true
        cpp.keywords.formUnion(words("""
        alignas alignof and asm bitand bitor catch class co_await co_return co_yield compl concept \
        consteval constexpr constinit const_cast decltype delete dynamic_cast explicit export friend \
        mutable namespace new noexcept not operator or private protected public reinterpret_cast \
        requires static_assert static_cast template this thread_local throw try typeid typename using \
        virtual xor
        """))
        cpp.types.formUnion(words("""
        std string wstring vector map unordered_map set unordered_set array pair tuple optional variant \
        shared_ptr unique_ptr weak_ptr function nullptr_t wchar_t char8_t char16_t char32_t
        """))
        cpp.constants.formUnion(words("nullptr"))
        out.append(cpp)

        var objc = cpp
        objc.id = "objc"
        objc.name = "Objective-C"
        objc.extensions = ["m", "mm"]
        objc.attributeSigils = [at]
        objc.constants.formUnion(words("nil Nil YES NO"))
        objc.types.formUnion(words("id SEL IMP Class BOOL NSString NSArray NSDictionary NSObject instancetype"))
        out.append(objc)

        // MARK: Java / Kotlin
        var java = Language(id: "java", name: "Java", extensions: ["java"])
        java.lineComments = [u16("//")]
        java.blockOpen = u16("/*"); java.blockClose = u16("*/")
        java.quotes = u16("\"'")
        java.multiStrings = [MultiString("\"\"\"")]
        java.attributeSigils = [at]
        java.capitalizedAreTypes = true
        java.keywords = words("""
        abstract assert break case catch class const continue default do else enum extends final finally \
        for goto if implements import instanceof interface native new package private protected public \
        return static strictfp super switch synchronized this throw throws transient try var void \
        volatile while record sealed permits yield
        """)
        java.types = words("boolean byte char double float int long short String Object Integer Double Boolean List Map Set")
        java.constants = words("true false null")
        out.append(java)

        var kotlin = Language(id: "kotlin", name: "Kotlin", extensions: ["kt", "kts"])
        kotlin.lineComments = [u16("//")]
        kotlin.blockOpen = u16("/*"); kotlin.blockClose = u16("*/"); kotlin.blockNested = true
        kotlin.quotes = u16("\"'")
        kotlin.multiStrings = [MultiString("\"\"\"")]
        kotlin.attributeSigils = [at]
        kotlin.capitalizedAreTypes = true
        kotlin.keywords = words("""
        as break by catch class companion const constructor continue crossinline data delegate do dynamic \
        else enum external final finally for fun get if import in infix init inline inner interface \
        internal is lateinit noinline object open operator out override package private protected public \
        reified return sealed set super suspend tailrec this throw try typealias typeof val var vararg when where while
        """)
        kotlin.types = words("Int Long Short Byte Float Double Boolean Char String Array List Map Set Unit Nothing Any")
        kotlin.constants = words("true false null it")
        out.append(kotlin)

        // MARK: Ruby
        var ruby = Language(id: "ruby", name: "Ruby",
                            extensions: ["rb", "rake", "gemspec"],
                            filenames: ["Gemfile", "Rakefile", "Podfile", "Fastfile"])
        ruby.lineComments = [u16("#")]
        ruby.quotes = u16("\"'")
        ruby.identifierExtras = [question, bang]
        ruby.capitalizedAreTypes = true
        ruby.keywords = words("""
        alias and begin break case class def defined? do else elsif end ensure for if in module next not \
        or redo require require_relative rescue retry return self super then undef unless until when while \
        yield attr_accessor attr_reader attr_writer lambda proc
        """)
        ruby.constants = words("true false nil __FILE__ __LINE__")
        out.append(ruby)

        // MARK: PHP
        var php = Language(id: "php", name: "PHP", extensions: ["php", "phtml"])
        php.lineComments = [u16("//"), u16("#")]
        php.blockOpen = u16("/*"); php.blockClose = u16("*/")
        php.quotes = u16("\"'")
        php.identifierExtras = [dollar]
        php.capitalizedAreTypes = true
        php.keywords = words("""
        abstract and array as break callable case catch class clone const continue declare default do echo \
        else elseif empty enddeclare endfor endforeach endif endswitch endwhile enum extends final finally \
        fn for foreach function global goto if implements include include_once instanceof insteadof \
        interface isset list match namespace new or print private protected public readonly require \
        require_once return static switch throw trait try unset use var while xor yield
        """)
        php.constants = words("true false null TRUE FALSE NULL")
        out.append(php)

        // MARK: Shell
        var shell = Language(id: "shell", name: "Shell",
                             extensions: ["sh", "bash", "zsh", "fish", "command", "zshrc", "bashrc"],
                             filenames: [".zshrc", ".bashrc", ".bash_profile", ".profile", ".zprofile"])
        shell.lineComments = [u16("#")]
        shell.quotes = u16("\"'")
        shell.identifierExtras = [dash]
        shell.indentUnit = "  "
        shell.keywords = words("""
        if then else elif fi case esac for while until do done in function select time coproc return \
        break continue local export readonly declare typeset unset shift source alias eval exec exit trap set
        """)
        shell.types = words("""
        echo printf cd pwd ls cat grep sed awk cut sort uniq head tail wc find xargs \
        mkdir rm mv cp chmod chown touch test read tr tee curl git make sudo env which
        """)
        shell.constants = words("true false")
        out.append(shell)

        // MARK: YAML
        var yaml = Language(id: "yaml", name: "YAML",
                            extensions: ["yml", "yaml"],
                            filenames: [".gitlab-ci.yml", "docker-compose.yml"])
        yaml.lineComments = [u16("#")]
        yaml.quotes = u16("\"'")
        yaml.identifierExtras = [dash]
        yaml.identBeforeColonIsProperty = true
        yaml.colonOpensBlock = true
        yaml.indentUnit = "  "
        yaml.constants = words("true false null yes no on off True False Null ~")
        out.append(yaml)

        // MARK: TOML / INI
        var toml = Language(id: "toml", name: "TOML",
                            extensions: ["toml", "ini", "cfg", "conf"],
                            filenames: ["Cargo.toml", "pyproject.toml", ".gitconfig"])
        toml.lineComments = [u16("#"), u16(";")]
        toml.quotes = u16("\"'")
        toml.multiStrings = [MultiString("\"\"\""), MultiString("'''", escapes: false)]
        toml.identifierExtras = [dash]
        toml.identBeforeColonIsProperty = true
        toml.constants = words("true false")
        out.append(toml)

        // MARK: CSS family
        var css = Language(id: "css", name: "CSS", extensions: ["css", "scss", "sass", "less"])
        css.lineComments = [u16("//")]
        css.blockOpen = u16("/*"); css.blockClose = u16("*/")
        css.quotes = u16("\"'")
        css.identifierExtras = [dash, at, dollar]
        css.identBeforeColonIsProperty = true
        css.indentUnit = "  "
        css.keywords = words("""
        @media @import @charset @font-face @keyframes @supports @page @namespace @layer @container \
        @property @use @mixin @include @extend @function @return @if @else @each @for @while \
        important inherit initial unset revert var calc from to and not only
        """)
        css.types = words("""
        color background background-color background-image border border-radius box-shadow display flex \
        flex-direction align-items justify-content gap grid grid-template-columns grid-template-rows \
        margin margin-top margin-bottom margin-left margin-right margin-inline margin-block padding \
        padding-inline padding-block position top right bottom left inset width height min-width max-width \
        min-height max-height font font-family font-size font-weight line-height letter-spacing text-align \
        text-decoration transform transition opacity overflow z-index cursor content direction \
        writing-mode unicode-bidi inset-inline-start inset-inline-end border-inline-start
        """)
        out.append(css)

        // MARK: SQL
        var sql = Language(id: "sql", name: "SQL", extensions: ["sql"])
        sql.lineComments = [u16("--")]
        sql.blockOpen = u16("/*"); sql.blockClose = u16("*/")
        sql.quotes = u16("\"'`")
        sql.keywords = words("""
        SELECT FROM WHERE INSERT INTO VALUES UPDATE SET DELETE CREATE TABLE ALTER DROP INDEX VIEW JOIN \
        INNER LEFT RIGHT FULL OUTER CROSS ON GROUP BY ORDER HAVING LIMIT OFFSET UNION ALL DISTINCT AS \
        AND OR NOT IN EXISTS BETWEEN LIKE ILIKE IS CASE WHEN THEN ELSE END WITH RETURNING PRIMARY KEY \
        FOREIGN REFERENCES CONSTRAINT DEFAULT UNIQUE CHECK CASCADE BEGIN COMMIT ROLLBACK TRANSACTION \
        select from where insert into values update set delete create table alter drop index view join \
        inner left right outer on group by order having limit offset union all distinct as and or not in \
        exists between like is case when then else end with returning
        """)
        sql.types = words("""
        INT INTEGER BIGINT SMALLINT DECIMAL NUMERIC REAL DOUBLE FLOAT CHAR VARCHAR TEXT \
        DATE TIME TIMESTAMP BOOLEAN BLOB JSON JSONB UUID SERIAL
        """)
        sql.constants = words("NULL TRUE FALSE null true false")
        out.append(sql)

        // MARK: Lua
        var lua = Language(id: "lua", name: "Lua", extensions: ["lua"])
        lua.lineComments = [u16("--")]
        lua.blockOpen = u16("--[["); lua.blockClose = u16("]]")
        lua.quotes = u16("\"'")
        lua.multiStrings = [MultiString("[[", "]]", escapes: false)]
        lua.keywords = words("and break do else elseif end for function goto if in local not or repeat return then until while")
        lua.constants = words("true false nil self")
        lua.types = words("string table math io os coroutine require print pairs ipairs type tostring tonumber")
        out.append(lua)

        // MARK: HTML / XML
        var html = Language(id: "html", name: "HTML",
                            extensions: ["html", "htm", "xhtml", "vue", "svelte"])
        html.style = .markup
        html.blockOpen = u16("<!--"); html.blockClose = u16("-->")
        html.quotes = u16("\"'")
        html.identifierExtras = [dash]
        html.indentUnit = "  "
        html.commentPrefix = nil
        out.append(html)

        var xml = html
        xml.id = "xml"
        xml.name = "XML"
        xml.extensions = ["xml", "svg", "plist", "xib", "storyboard", "xsd", "xsl"]
        out.append(xml)

        // MARK: Markdown
        var md = Language(id: "markdown", name: "Markdown",
                          extensions: ["md", "markdown", "mdown", "mkd", "mdx"],
                          filenames: ["README", "CHANGELOG", "LICENSE"])
        md.style = .markdown
        md.indentUnit = "  "
        out.append(md)

        return out
    }
}
