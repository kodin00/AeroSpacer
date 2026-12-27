struct PosArgParserInput: ArgParserInput {
    /*conforms*/ let index: Int
    /*conforms*/ let args: StrArrSlice
    var sawDoubleDash: Bool
    /*conforms*/ var hasInlineValue: Bool { false }

    var arg: String { args[index] }
}

struct SubArgParserInput: ArgParserInput {
    let superArg: String
    /*conforms*/ let index: Int
    /*conforms*/ let args: StrArrSlice
    /*conforms*/ let hasInlineValue: Bool

    var argOrNil: String? { args.getOrNil(atIndex: index) }
}

protocol ArgParserInput {
    var index: Int { get }
    var args: StrArrSlice { get }
    /// The arg at `index` was passed as '--flag=value'. It's always a value, even if it starts with a dash
    var hasInlineValue: Bool { get }
}

extension ArgParserInput {
    func getOrNil(relativeIndex i: Int) -> String? { args.getOrNil(atIndex: index + i) }

    private func isFlag(atIndex i: Int) -> Bool { args[i].isCliDashFlag && !(hasInlineValue && i == index) }

    func nonFlagArgs() -> ArrSlice<String> {
        var i = index
        while args.indices.contains(i) && !isFlag(atIndex: i) {
            i += 1
        }
        return args.slice(index ..< i).orDie()
    }

    func nonFlagArgOrNil() -> String? {
        args.getOrNil(atIndex: index)?.takeIf { _ in !isFlag(atIndex: index) }
    }
}

extension String {
    public var isCliDashFlag: Bool {
        self != "--" && self != "-" && starts(with: "-")
    }
}
