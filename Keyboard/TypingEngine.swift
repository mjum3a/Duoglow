import Foundation

// A small, immutable offline index. Kept independent of UIKit so the behavior can
// be regression-tested on every build. No keystroke history or network access.
struct MikeyTypingEngine {
    let ranks: [String:Int]
    let sorted: [String]
    let buckets: [String:[String]]
    let arabic: Bool
    static let englishTypos: [String:String] = [
        "teh":"the","adn":"and","hte":"the","taht":"that","thier":"their",
        "recieve":"receive","recieved":"received","becuase":"because","beacuse":"because",
        "wierd":"weird","freind":"friend","definately":"definitely","seperate":"separate",
        "occured":"occurred","tommorow":"tomorrow","tomorow":"tomorrow","adress":"address",
        "realy":"really","remeber":"remember","alot":"a lot","dont":"don't","cant":"can't",
        "wont":"won't","didnt":"didn't","doesnt":"doesn't","isnt":"isn't","wasnt":"wasn't",
        "im":"I'm","ive":"I've","youre":"you're","thats":"that's","whats":"what's",
        "shouldnt":"shouldn't","couldnt":"couldn't","wouldnt":"wouldn't","havent":"haven't"
    ]
    init(words:[String],arabic:Bool) {
        self.arabic=arabic
        var ranks:[String:Int]=[:],buckets:[String:[String]]=[:]
        for (rank,raw) in words.enumerated() {
            let word=raw.lowercased()
            guard word.count>=2,word.count<=24,word.allSatisfy({$0.isLetter}),ranks[word]==nil else{continue}
            ranks[word]=rank
            if let first=word.first {buckets["\(first):\(word.count)",default:[]].append(word)}
        }
        self.ranks=ranks;self.sorted=ranks.keys.sorted();self.buckets=buckets
    }
    static func caseMatched(_ result:String,_ original:String)->String {
        if original.count>1 && original==original.uppercased() && original != original.lowercased(){return result.uppercased()}
        if original.first?.isUppercase == true{return result.prefix(1).uppercased()+String(result.dropFirst())}
        return result
    }
    static func correctionForKnownTypo(_ token:String)->String? {
        // "cant" is a real word, "im" may be an abbreviation; leave deliberate all-caps alone.
        guard token != token.uppercased() || token.count==1 else{return nil}
        return englishTypos[token.lowercased()].map{caseMatched($0,token)}
    }
    static func oneEdit(_ a:String,_ b:String)->Bool {
        let x=Array(a),y=Array(b)
        guard x != y,abs(x.count-y.count)<=1 else{return false}
        if x.count==y.count {
            let d=x.indices.filter{x[$0] != y[$0]}
            return d.count==1 || (d.count==2 && d[1]==d[0]+1 && x[d[0]]==y[d[1]] && x[d[1]]==y[d[0]])
        }
        let short=x.count<y.count ? x:y,long=x.count<y.count ? y:x
        var i=0,j=0,skips=0
        while i<short.count && j<long.count {
            if short[i]==long[j]{i+=1;j+=1}else{skips+=1;j+=1;if skips>1{return false}}
        }
        return i==short.count
    }
    func completions(_ token:String,limit:Int=5)->[String] {
        let prefix=token.lowercased();guard !prefix.isEmpty else{return []}
        var lo=0,hi=sorted.count
        while lo<hi {let mid=(lo+hi)/2;if sorted[mid]<prefix{lo=mid+1}else{hi=mid}}
        var results:[String]=[],i=lo
        while i<sorted.count,sorted[i].hasPrefix(prefix) {
            if sorted[i] != prefix{results.append(sorted[i])};i+=1
        }
        return results.sorted{(ranks[$0] ?? Int.max)<(ranks[$1] ?? Int.max)}.prefix(limit).map{Self.caseMatched($0,token)}
    }
    func correction(_ token:String)->String? {
        guard !arabic,token.count>=3,token.count<=24,token.allSatisfy({$0.isLetter}),token==token.lowercased() || token == token.capitalized else{return nil}
        if let direct=Self.correctionForKnownTypo(token){return direct}
        let lower=token.lowercased()
        // Never auto-replace a known word, a likely proper noun, or a very short token.
        guard token==lower,lower.count>=4,ranks[lower]==nil,let first=lower.first else{return nil}
        var candidates:[String]=[]
        for length in (lower.count-1)...(lower.count+1) {
            for candidate in buckets["\(first):\(length)"] ?? [] where Self.oneEdit(lower,candidate) {
                candidates.append(candidate)
            }
        }
        candidates.sort{(ranks[$0] ?? Int.max)<(ranks[$1] ?? Int.max)}
        guard let best=candidates.first,let rank=ranks[best],rank<3500 else{return nil}
        // Multiple plausible words? Show the suggestions, but don't replace the user's input.
        if candidates.count>1,let next=ranks[candidates[1]],next < max(250,rank*4){return nil}
        return Self.caseMatched(best,token)
    }
    static func trailingToken(_ text:String,email:Bool=false)->String {
        let allowed=CharacterSet(charactersIn:"@._+-")
        return String(text.reversed().prefix{ c in
            c.isLetter || (email && (c.isNumber || c.unicodeScalars.allSatisfy{allowed.contains($0)}))
        }.reversed())
    }
    static func isEmail(_ raw:String)->Bool {
        let text=raw.trimmingCharacters(in:.whitespacesAndNewlines)
        guard text.count<=254, !text.contains(where:{$0.isWhitespace}) else{return false}
        let parts=text.split(separator:"@",omittingEmptySubsequences:false)
        guard parts.count==2,!parts[0].isEmpty,parts[1].contains("."),!parts[1].hasPrefix("."),!parts[1].hasSuffix(".") else{return false}
        let allowed=CharacterSet.alphanumerics.union(CharacterSet(charactersIn:"._+-@"))
        return text.unicodeScalars.allSatisfy{allowed.contains($0)}
    }
    static func rightToLeft(near text:String,fallback:Bool)->Bool {
        for c in text.reversed() where c.isLetter {
            for scalar in c.unicodeScalars {
                let value=scalar.value
                if (0x0590...0x08FF).contains(value) || (0xFB1D...0xFDFF).contains(value) || (0xFE70...0xFEFF).contains(value) {return true}
            }
            return false
        }
        return fallback
    }
    // The proxy works with logical character offsets. Never infer visual line
    // wrapping from text length, and never send one IPC call per pixel.
    static func cursorStep(delta:Double,pointsPerCharacter:Double=5.5)->Int {
        guard delta.isFinite,pointsPerCharacter.isFinite,pointsPerCharacter>0 else{return 0}
        return Int(max(-8,min(8,delta/pointsPerCharacter)))
    }
}
