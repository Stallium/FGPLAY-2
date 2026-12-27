#ifndef RPGMR_FILENAME_INDEX_H
#define RPGMR_FILENAME_INDEX_H

#include <algorithm>
#include <numeric>
#include <string>
#include <vector>

// Secondary index for the immutable, case-normalized path cache. Keep the
// original enumeration order: a handler may reject one extension and accept
// another, and changing that order would change which asset a game loads.
class FilenameIndex {
    std::vector<size_t> order;
public:
    void build(const std::vector<std::string> &names) {
        order.resize(names.size());
        std::iota(order.begin(), order.end(), size_t(0));
        std::sort(order.begin(), order.end(), [&](size_t a, size_t b) {
            return names[a] < names[b];
        });
    }

    std::vector<size_t> matches(const std::vector<std::string> &names,
                              const std::string &requested) const {
        std::vector<size_t> result;
        auto begin = std::lower_bound(order.begin(), order.end(), requested,
            [&](size_t index, const std::string &key) { return names[index] < key; });
        for (auto it = begin; it != order.end(); ++it) {
            const std::string &name = names[*it];
            if (name.compare(0, requested.size(), requested) != 0) break;
            if (name.size() == requested.size() || name[requested.size()] == '.')
                result.push_back(*it);
        }
        std::sort(result.begin(), result.end());
        return result;
    }
};
#endif
