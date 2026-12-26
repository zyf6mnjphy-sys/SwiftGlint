using System;
using System.Collections.Generic;
using System.IO;
using System.IO.Compression;
using System.Linq;
using System.Text;

// A sorted, offset-indexed UTF-8 table. The GUI loads only 4 bytes per record.
// No SQL provider, service or network requests are needed during lookup.
public sealed class DictionaryIndex : IDisposable
{
    const int Format = 0x53474431;
    readonly BinaryReader reader;
    readonly int[] offsets;
    public int Count { get { return offsets.Length; } }

    public DictionaryIndex(string path)
    {
        reader = new BinaryReader(File.OpenRead(path));
        try
        {
            if (reader.ReadInt32() != Format) throw new InvalidDataException("词典版本不支持");
            int count = reader.ReadInt32();
            if (count < 1 || count > 5000000 || reader.BaseStream.Length < 8 + count * 4)
                throw new InvalidDataException("词典不完整");
            offsets = new int[count];
            for (int i = 0; i < count; i++) offsets[i] = reader.ReadInt32();
        }
        catch { reader.Dispose(); throw; }
    }

    public void Dispose() { reader.Dispose(); }

    static string Key(string value) { return value.Trim().Normalize().ToLowerInvariant(); }

    public List<string> Lookup(string word, bool complete)
    {
        var result = new List<string>();
        string key = Key(word);
        if (key.Length == 0 || key.Length > 120) return result;
        int left = 0, right = Count;
        while (left < right)
        {
            int middle = left + (right - left) / 2;
            reader.BaseStream.Position = offsets[middle];
            if (String.CompareOrdinal(reader.ReadString(), key) < 0) left = middle + 1;
            else right = middle;
        }
        for (int i = left; i < Count && result.Count < 6; i++)
        {
            reader.BaseStream.Position = offsets[i];
            string candidate = reader.ReadString();
            if (!candidate.StartsWith(key, StringComparison.Ordinal)) break;
            if (candidate == key) { result.Add(reader.ReadString()); return result; }
            if (!complete) break;
            result.Add(candidate + "  ·  " + reader.ReadString());
        }
        return result;
    }

    internal static string[] Csv(string text)
    {
        // Only the first four fields are needed. ECDICT uses literal backslash-n in definitions.
        var values = new List<string>();
        bool quoted = false;
        var field = new StringBuilder();
        for (int i = 0; i < text.Length; i++)
        {
            char c = text[i];
            if (c == '"')
            {
                if (quoted && i + 1 < text.Length && text[i + 1] == '"') { i++; field.Append('"'); }
                else quoted = !quoted;
            }
            else if (!quoted && c == ',')
            {
                values.Add(field.ToString());
                if (values.Count == 4) return values.ToArray();
                field.Clear();
            }
            else field.Append(c);
        }
        values.Add(field.ToString());
        return values.ToArray();
    }

    static void Add(Dictionary<string,string> data, string raw, string meaning)
    {
        string key = Key(raw);
        if (key.Length == 0 || meaning.Length == 0 || key.Length > 120) return;
        string previous;
        if (!data.TryGetValue(key, out previous)) data.Add(key, meaning);
        else if (!previous.Contains(meaning) && previous.Length < 4000) data[key] = previous + "\r\n" + meaning;
    }

    static void ReadChinese(Dictionary<string,string> data, TextReader input)
    {
        string line;
        while ((line = input.ReadLine()) != null)
        {
            if (line.Length == 0 || line[0] == '#') continue;
            int first = line.IndexOf(' '), second = line.IndexOf(" [", StringComparison.Ordinal);
            int start = line.IndexOf(" /", StringComparison.Ordinal);
            if (first < 1 || second <= first || start <= second) continue;
            string meaning = line.Substring(start + 2).TrimEnd('/').Replace("/", "  ·  ");
            Add(data, line.Substring(0, first), meaning);
            Add(data, line.Substring(first + 1, second - first - 1), meaning);
        }
    }

    static void ReadEnglish(Dictionary<string,string> data, TextReader input)
    {
        string line;
        while ((line = input.ReadLine()) != null)
        {
            var fields = Csv(line);
            if (fields.Length < 4 || (fields[0] == "word" && fields[1] == "phonetic")) continue;
            string meaning = String.IsNullOrWhiteSpace(fields[3]) ? fields[2] : fields[3];
            if (meaning == "") continue;
            Add(data, fields[0], (fields[1] == "" ? "" : "/" + fields[1] + "/\r\n") + meaning.Replace("\\n", "\r\n"));
        }
    }

    internal static void Build(TextReader zh, TextReader en, string path)
    {
        var data = new Dictionary<string,string>(StringComparer.Ordinal);
        ReadChinese(data, zh);
        ReadEnglish(data, en);
        string[] words = data.Keys.ToArray();
        Array.Sort(words, StringComparer.Ordinal);
        using (var output = new BinaryWriter(File.Create(path)))
        {
            output.Write(Format);
            output.Write(words.Length);
            int[] positions = new int[words.Length];
            long table = output.BaseStream.Position;
            output.BaseStream.Position += words.Length * 4;
            for (int i = 0; i < words.Length; i++)
            {
                positions[i] = checked((int)output.BaseStream.Position);
                output.Write(words[i]);
                output.Write(data[words[i]]);
            }
            output.BaseStream.Position = table;
            foreach (int position in positions) output.Write(position);
        }
    }

    public static void Install(string source, string destination)
    {
        Directory.CreateDirectory(destination);
        string temp = Path.Combine(destination, Guid.NewGuid().ToString("N") + ".tmp");
        string path = Path.Combine(destination, "words.bin");
        try
        {
            using (var gz = new GZipStream(File.OpenRead(Path.Combine(source, "cedict.gz")), CompressionMode.Decompress))
            using (var zh = new StreamReader(gz))
            using (var en = File.OpenText(Path.Combine(source, "ecdict.csv"))) Build(zh, en, temp);
            using (var index = new DictionaryIndex(temp))
            {
                if (index.Count < 300000 || !index.Lookup("苹果", false).Any(x => x.ToLowerInvariant().Contains("apple"))
                    || !index.Lookup("apple", false).Any(x => x.Contains("苹果")))
                    throw new InvalidDataException("双向词典验证失败");
                Console.WriteLine("Validated {0:N0} terms", index.Count);
            }
            File.Copy(Path.Combine(source, "ECDICT-LICENSE"), Path.Combine(destination, "ECDICT-LICENSE.txt"), true);
            File.WriteAllText(Path.Combine(destination, "CC-CEDICT.txt"),
                "CC-CEDICT, published by MDBG. Derived from CEDICT, Copyright (C) 1997, 1998 Paul Andrew Denisowski.\r\n" +
                "https://www.mdbg.net/chinese/dictionary?page=cc-cedict\r\n" +
                "Chinese-English entries normalized and indexed by SwiftGlint. These entries and adaptations are licensed under CC BY-SA 4.0.\r\n" +
                "https://creativecommons.org/licenses/by-sa/4.0/\r\n");
            if (File.Exists(path)) File.Replace(temp, path, null);
            else File.Move(temp, path);
        }
        finally { if (File.Exists(temp)) File.Delete(temp); }
    }
}
