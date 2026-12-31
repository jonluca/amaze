#include "CPrismOptimizer.h"

#include "Highs.h"

#include <algorithm>
#include <array>
#include <bitset>
#include <cmath>
#include <cstdint>
#include <initializer_list>
#include <iterator>
#include <optional>
#include <set>
#include <utility>
#include <vector>

namespace {

constexpr double kProofTolerance = 1e-6;
constexpr std::array<int, 4> kRowDelta = {-1, 1, 0, 0};
constexpr std::array<int, 4> kColumnDelta = {0, 0, -1, 1};

struct Cancellation {
    PrismOptimizerCancelCallback callback;
    void *context;
    bool interrupted = false;

    bool check() {
        interrupted = interrupted || (callback && callback(context) != 0);
        return interrupted;
    }

    void poll() {
        if (check()) throw PrismOptimizerStatusCancelled;
    }
};

using Cells = std::bitset<256>; // At most 16 × 16.
using Route = std::vector<int>; // Edge IDs, translated to swipe directions only at the C boundary.
using Cuts = std::set<std::vector<int>>;

struct Edge {
    int source;
    int destination;
    uint8_t direction;
    Cells painted;
};

struct Graph {
    struct Stop {
        int cell;
        std::vector<int> outgoing, incoming;
    };
    Cells remaining;
    std::vector<Stop> nodes;
    std::vector<Edge> edges;
    std::vector<std::vector<int>> requirements;
    std::vector<size_t> independent;
};

PrismOptimizerResult failure(PrismOptimizerStatus status) {
    return {status, -1, 0, -1};
}

// Bit i marks a path to this stop avoiding every swipe blocked by constraint i.
// A stop dominates another iff the latter cannot be reached without the former.
template<typename Mask>
std::vector<Mask> reachableAvoiding(const Graph &graph, const std::vector<Mask> &allowed,
                                    Mask initial, Cancellation &cancellation) {
    std::vector<Mask> reachable(graph.nodes.size());
    reachable[0] = initial;
    bool changed;
    do {
        cancellation.poll();
        changed = false;
        for (size_t i = 0; i < graph.edges.size(); ++i) {
            const auto &edge = graph.edges[i];
            auto &target = reachable[edge.destination];
            const auto updated = target | (reachable[edge.source] & allowed[i]);
            changed |= updated != target;
            target = updated;
        }
    } while (changed);
    return reachable;
}

void addDominatorCuts(Graph &graph, Cancellation &cancellation) {
    std::vector<Cells> allowed(graph.edges.size(), Cells{}.set());
    for (size_t i = 0; i < graph.edges.size(); ++i) allowed[i].reset(graph.edges[i].destination);
    auto dominators = reachableAvoiding(graph, allowed, Cells{}.set().reset(0), cancellation);
    for (auto &stops : dominators) stops.flip(); // Complement the sets of avoidable stops.

    // Any painting swipe first visits the source's dominators, then the destination.
    Cells mandatory;
    for (const auto &requirement : graph.requirements) {
        Cells common;
        common.set();
        for (int edge : requirement) {
            const auto &swipe = graph.edges[edge];
            auto stops = dominators[swipe.source];
            common &= stops.set(swipe.destination);
        }
        mandatory |= common;
    }
    // A first entry to a mandatory stop (or reversible pair containing it)
    // cannot come from a source dominated by any member of that set.
    const auto requireEntry = [&](std::initializer_list<int> group) {
        Cells stops;
        for (int node : group) stops.set(node);
        auto &entries = graph.requirements.emplace_back();
        for (int node : group)
            for (int edge : graph.nodes[node].incoming)
                if ((dominators[graph.edges[edge].source] & stops).none()) entries.push_back(edge);
        std::sort(entries.begin(), entries.end());
    };
    for (int node = 1; node < static_cast<int>(graph.nodes.size()); ++node) {
        if (!mandatory[node]) continue;
        requireEntry({node});
        for (int edge : graph.nodes[node].outgoing) {
            const int other = graph.edges[edge].destination;
            if (other == 0 || (mandatory[other] && other < node)) continue;
            const auto &exits = graph.nodes[other].outgoing;
            const auto returns = [&](int e) { return graph.edges[e].destination == node; };
            if (std::any_of(exits.begin(), exits.end(), returns)) requireEntry({node, other});
        }
    }
}

// Compute every avoid-one-requirement reachability test in parallel.
// If B cannot be reached without satisfying A, a search tracking B can
// omit A. Keep all the original rows to strengthen the LP relaxation.
std::vector<size_t> independentRequirements(const Graph &graph, Cancellation &cancellation) {
    // Each stop has at most two reversible neighbors (one per axis), so
    // original cells, mandatory stops and reversible pairs total ≤ 3×256.
    using Mask = std::bitset<3 * 256>;
    std::vector<Mask> allowed(graph.edges.size(), Mask{}.set());
    for (size_t i = 0; i < graph.requirements.size(); ++i)
        for (int edge : graph.requirements[i]) allowed[edge].reset(i);

    const auto reachable = reachableAvoiding(graph, allowed, Mask{}.set(), cancellation);
    // Work backwards, keeping one representative of equivalent requirements.
    // A removed prerequisite is still implied if its witness is later removed:
    // the next witness implies both by transitivity.
    Mask needed;
    needed.set();
    for (size_t i = graph.requirements.size(); i-- > 0;) {
        if (!needed[i]) continue;
        Mask alternatives;
        for (int edge : graph.requirements[i])
            alternatives |= reachable[graph.edges[edge].source] & allowed[edge];
        needed &= alternatives.set(i);
    }
    std::vector<size_t> required;
    for (size_t i = 0; i < graph.requirements.size(); ++i)
        if (needed[i]) required.push_back(i);
    return required;
}

Graph makeGraph(int width, int height, const uint8_t *open, int start,
                Cells remaining, Cancellation &cancellation) {
    Graph graph{};
    graph.remaining = remaining;
    std::vector<std::vector<int>> coveringEdges(width * height);
    graph.nodes.reserve(width * height);
    graph.nodes.push_back({start, {}, {}});
    std::vector<int> index(width * height, -1);
    index[start] = 0;

    // Only wall-stop positions (and the supplied start) are movement states.
    for (size_t source = 0; source < graph.nodes.size(); ++source) {
        cancellation.poll();
        const int sourceCell = graph.nodes[source].cell;
        auto &outgoing = graph.nodes[source].outgoing;
        outgoing.reserve(4);
        for (uint8_t direction = 0; direction < 4; ++direction) {
            int row = sourceCell / width;
            int column = sourceCell % width;
            const int edge = static_cast<int>(graph.edges.size());
            Cells painted;
            int destination = sourceCell;
            for (;;) {
                row += kRowDelta[direction];
                column += kColumnDelta[direction];
                if (row < 0 || row >= height || column < 0 || column >= width ||
                    !open[row * width + column]) break;
                destination = row * width + column;
                painted.set(destination);
                if (remaining[destination]) coveringEdges[destination].push_back(edge);
            }
            if (destination == sourceCell) continue;
            if (index[destination] < 0) {
                index[destination] = static_cast<int>(graph.nodes.size());
                graph.nodes.push_back({destination, {}, {}});
            }
            outgoing.push_back(edge);
            graph.nodes[index[destination]].incoming.push_back(edge);
            graph.edges.push_back({static_cast<int>(source), index[destination], direction, painted});
        }
    }

    for (int cell = 0; cell < width * height; ++cell) {
        if (!remaining[cell]) continue;
        if (coveringEdges[cell].empty()) throw PrismOptimizerStatusInfeasible;
        graph.requirements.push_back(std::move(coveringEdges[cell]));
    }
    addDominatorCuts(graph, cancellation);
    // If every edge satisfying A also satisfies B, we can drop B. Keep
    // only inclusion-minimal requirements. This changes no feasible route.
    std::sort(graph.requirements.begin(), graph.requirements.end(),
              [](const auto &left, const auto &right) {
                  return left.size() == right.size() ? left < right : left.size() < right.size();
              });
    if (graph.requirements.front().empty()) throw PrismOptimizerStatusInfeasible;
    std::vector<std::vector<int>> necessary;
    // A sorted subset starts with an edge of its candidate superset.
    // Index each retained row by that first edge to avoid quadratic scans.
    std::vector<int> first(graph.edges.size(), -1), next;
    for (auto &requirement : graph.requirements) {
        cancellation.poll();
        const bool redundant = std::any_of(requirement.begin(), requirement.end(), [&](int edge) {
            for (int i = first[edge]; i >= 0; i = next[i]) {
                const auto &kept = necessary[i];
                if (std::includes(requirement.begin(), requirement.end(), kept.begin(), kept.end()))
                    return true;
            }
            return false;
        });
        if (!redundant) {
            const int edge = requirement.front();
            next.push_back(first[edge]);
            first[edge] = static_cast<int>(necessary.size());
            necessary.push_back(std::move(requirement));
        }
    }
    graph.requirements = std::move(necessary);
    graph.independent = independentRequirements(graph, cancellation);
    return graph;
}

// Only a covering hint provides a bound. Ignore blocked swipes and trailing input.
Route verifiedHint(const Graph &graph, const uint8_t *directions, int count, Cancellation &cancellation) {
    auto remaining = graph.remaining;
    int position = 0;
    Route route;
    for (int index = 0; index < count && remaining.any(); ++index) {
        cancellation.poll();
        if (directions[index] > 3) return {};
        for (int edge : graph.nodes[position].outgoing) {
            const auto &value = graph.edges[edge];
            if (value.direction != directions[index]) continue;
            if (route.size() == PrismOptimizerMaximumRouteCount) return {};
            route.push_back(edge);
            remaining &= ~value.painted;
            position = value.destination;
            break;
        }
    }
    if (remaining.any()) route.clear();
    return route;
}

// The same unit-cost search finds an exact covering walk or the next
// greedy segment. Greedy search needs only one bit ("painted a new cell").
struct BreadthFirst {
    struct Step { int parent, edge; };
    std::vector<Step> path;
    std::vector<int> queue;

    template<typename EdgeMask>
    bool append(const Graph &graph, Route &route, int complete, EdgeMask edgeMask,
                int directionOffset, Cancellation &cancellation) {
        const int nodes = static_cast<int>(graph.nodes.size());
        const int start = route.empty() ? 0 : graph.edges[route.back()].destination;
        path.assign((complete + 1) * nodes, {-1, -1});
        path[start].parent = start;
        queue.assign(1, start);
        for (size_t head = 0; head < queue.size(); ++head) {
            if ((head & 255) == 0) cancellation.poll();
            const int state = queue[head];
            const auto &exits = graph.nodes[state % nodes].outgoing;
            auto it = exits.begin();
            while (it != exits.end() && graph.edges[*it].direction < directionOffset) ++it;
            for (size_t i = 0; i < exits.size(); ++i) {
                if (it == exits.end()) it = exits.begin();
                const int edge = *it++;
                const int mask = (state / nodes) | edgeMask(edge);
                const int next = mask * nodes + graph.edges[edge].destination;
                if (path[next].parent >= 0) continue;
                path[next] = {state, edge};
                if (mask == complete) {
                    const auto previous = route.size();
                    for (int cursor = next; cursor != start; cursor = path[cursor].parent)
                        route.push_back(path[cursor].edge);
                    std::reverse(route.begin() + previous, route.end());
                    return true;
                }
                queue.push_back(next);
            }
        }
        return false;
    }
};

// The allocation cap selects an algorithm, never a limit on exact search.
std::optional<Route> solveSmallGraph(const Graph &graph, Cancellation &cancellation) {
    constexpr uint32_t kMaximumStates = 1u << 16;
    const auto count = graph.independent.size();
    if (count > 16 || (1u << count) * graph.nodes.size() > kMaximumStates) return std::nullopt;
    std::vector<int> masks(graph.edges.size());
    for (size_t i = 0; i < count; ++i)
        for (int edge : graph.requirements[graph.independent[i]]) masks[edge] |= 1 << i;

    Route route;
    const auto paint = [&](int edge) { return masks[edge]; };
    if (!BreadthFirst{}.append(graph, route, (1 << count) - 1, paint, 0, cancellation))
        throw PrismOptimizerStatusInfeasible;
    return route;
}

Route greedyRoute(const Graph &graph, int offset, Cancellation &cancellation) {
    BreadthFirst search;
    Route route;
    auto remaining = graph.remaining;
    const auto paints = [&](int edge) { return (graph.edges[edge].painted & remaining).any(); };
    while (remaining.any()) {
        if (!search.append(graph, route, 1, paints, offset, cancellation)) return {};
        remaining &= ~graph.edges[route.back()].painted;
    }
    return route;
}

HighsLp makeModel(const Graph &graph, int upperBound, Cancellation &cancellation) {
    const auto edges = static_cast<HighsInt>(graph.edges.size());
    HighsLp lp;
    lp.num_col_ = edges;
    lp.sense_ = ObjSense::kMinimize;
    lp.col_cost_.assign(edges, 1);
    lp.col_lower_.assign(edges, 0);
    lp.col_upper_.assign(edges, upperBound);
    auto &matrix = lp.a_matrix_;
    matrix.format_ = MatrixFormat::kRowwise;
    matrix.start_.assign(1, 0);
    const auto finishRow = [&](double lower, double upper) {
        matrix.start_.push_back(static_cast<HighsInt>(matrix.index_.size()));
        lp.row_lower_.push_back(lower);
        lp.row_upper_.push_back(upper);
    };

    for (const auto &requirement : graph.requirements) {
        cancellation.poll();
        if (requirement.size() == 1) {
            lp.col_lower_[requirement.front()] = 1;
            continue;
        }
        // Requirements already contain sorted, distinct edges.
        matrix.index_.insert(matrix.index_.end(), requirement.begin(), requirement.end());
        matrix.value_.insert(matrix.value_.end(), requirement.size(), 1);
        finishRow(1, kHighsInf);
    }
    for (size_t node = 0; node < graph.nodes.size(); ++node) {
        // Only moving swipes are edges, so arrivals and departures are disjoint.
        const auto &out = graph.nodes[node].outgoing;
        const auto &in = graph.nodes[node].incoming;
        std::merge(out.begin(), out.end(), in.begin(), in.end(), std::back_inserter(matrix.index_));
        for (size_t i = matrix.value_.size(); i < matrix.index_.size(); ++i)
            matrix.value_.push_back(graph.edges[matrix.index_[i]].source == static_cast<int>(node) ? 1 : -1);
        // An Euler walk starts at node zero and may finish at any node.
        finishRow(node == 0 ? 0 : -1, node == 0 ? 1 : 0);
    }
    for (HighsInt edge = 0; edge < edges; ++edge) matrix.index_.push_back(edge);
    matrix.value_.insert(matrix.value_.end(), edges, 1);
    finishRow(0, upperBound);
    lp.num_row_ = static_cast<HighsInt>(lp.row_lower_.size());
    lp.setMatrixDimensions();
    return lp;
}

// For one coverage requirement, redirect every edge that paints it to a
// virtual sink. A covering walk must reach the sink on its first such swipe.
// Thus every start-to-sink cut must have at least one traversal. Separate
// violated cuts with unit-demand max flow, even for fractional LP solutions.
// A set excluding the start has at least as many arrivals as departures.
// A unit edge crossing either way therefore forces at least one arrival.
// Redirecting a requirement edge to the sink can only increase this cut
// capacity. Contract the endpoints of every unit edge once per LP solution.
struct CoverageNetwork {
    const Graph &graph;
    const std::vector<double> &values;
    const int sink;
    std::vector<int> component, parent, queue, target;
    std::vector<std::vector<int>> exits;
    std::vector<double> initial, residual;

    int root(int node) {
        while (node != component[node]) {
            component[node] = component[component[node]];
            node = component[node];
        }
        return node;
    }

    CoverageNetwork(const Graph &graph, const std::vector<double> &values)
        : graph(graph), values(values), sink(static_cast<int>(graph.nodes.size())), component(sink),
          parent(sink + 1), target(2 * graph.edges.size()), exits(sink + 1), initial(target.size()) {
        queue.reserve(sink);
        for (int node = 0; node < sink; ++node) component[node] = node;
        for (size_t i = 0; i < graph.edges.size(); ++i) {
            if (values[i] < 1 - kProofTolerance) continue;
            const auto &edge = graph.edges[i];
            const int a = root(edge.source), b = root(edge.destination);
            component[std::max(a, b)] = std::min(a, b); // Keep the start at zero.
        }
        for (int node = 0; node < sink; ++node) component[node] = root(node);
        for (int i = 0; i < static_cast<int>(graph.edges.size()); ++i) {
            const int from = component[graph.edges[i].source];
            const int to = component[graph.edges[i].destination];
            target[2 * i] = to;
            target[2 * i + 1] = from;
            if (values[i] <= 1e-9) continue;
            initial[2 * i] = values[i];
            exits[from].push_back(2 * i);
            if (from != to) exits[to].push_back(2 * i + 1);
        }
    }

    // On failure, parent marks the whole reachable side of the cut.
    bool search(bool backwards) {
        const int start = backwards ? sink : 0;
        const int goal = backwards ? 0 : sink;
        std::fill(parent.begin(), parent.end(), -1);
        queue.assign(1, start);
        parent[start] = 0;
        for (size_t head = 0; head < queue.size(); ++head) {
            const int node = queue[head];
            for (int arc : exits[node]) {
                // A redirected edge's reverse arc now leaves the sink.
                if (target[arc ^ 1] != node) continue;
                const int next = target[arc];
                if (parent[next] != -1 || residual[arc ^ backwards] <= 1e-9) continue;
                parent[next] = arc;
                if (next == goal) return true;
                queue.push_back(next);
            }
        }
        return false;
    }

    bool canDeliverUnit(Cancellation &cancellation) {
        double remaining = 1;
        while (remaining > kProofTolerance) {
            if (!search(false)) return false;
            cancellation.poll();
            double amount = remaining;
            for (int node = sink; node != 0; node = target[parent[node] ^ 1])
                amount = std::min(amount, residual[parent[node]]);
            for (int node = sink; node != 0; node = target[parent[node] ^ 1]) {
                residual[parent[node]] -= amount;
                residual[parent[node] ^ 1] += amount;
            }
            remaining -= amount;
        }
        return true;
    }

    // A completing path must cross the cut for the first time. Traverse
    // the original graph until that crossing to exclude unreachable sources
    // while still considering every zero-valued edge.
    void collectCut(bool backwards, Cuts &cuts) {
        std::vector<int> cut;
        double capacity = 0;
        Cells seen;
        seen.set(0);
        queue.assign(1, 0);
        for (size_t i = 0; i < queue.size(); ++i) {
            for (int edge : graph.nodes[queue[i]].outgoing) {
                const int next = graph.edges[edge].destination;
                const bool onSinkSide = (parent[target[2 * edge]] >= 0) == backwards;
                if (onSinkSide) {
                    cut.push_back(edge);
                    capacity += values[edge];
                } else if (!seen[next]) {
                    seen.set(next);
                    queue.push_back(next);
                }
            }
        }
        if (capacity < 1 - kProofTolerance) {
            std::sort(cut.begin(), cut.end());
            cuts.insert(std::move(cut));
        }
    }

    Cuts separate(Cancellation &cancellation) {
        Cuts cuts;
        // A flow satisfying B also reaches each prerequisite A on the way.
        for (size_t index : graph.independent) {
            cancellation.poll();
            const auto &requirement = graph.requirements[index];
            if (std::any_of(requirement.begin(), requirement.end(), [&](int edge) {
                return values[edge] >= 1 - kProofTolerance && component[graph.edges[edge].source] == 0;
            })) continue;

            residual = initial;
            auto &incoming = exits[sink];
            incoming.clear();
            for (int edge : requirement) {
                target[2 * edge] = sink;
                incoming.push_back(2 * edge + 1);
            }
            if (!canDeliverUnit(cancellation)) {
                collectCut(false, cuts);
                if (!search(true)) collectCut(true, cuts);
            }
            for (int edge : requirement)
                target[2 * edge] = component[graph.edges[edge].destination];
        }
        return cuts;
    }
};

// A branch can require moves beyond the first completion. Check the full
// walk against its branch bound, but only publish a shortest covering prefix.
std::optional<int> completion(const Graph &graph, const Route &route, Cancellation &cancellation) {
    auto remaining = graph.remaining;
    int position = 0, moves = 0;
    for (int id : route) {
        cancellation.poll();
        const auto &edge = graph.edges[id];
        if (edge.source != position) return std::nullopt;
        if (remaining.any()) ++moves;
        position = edge.destination;
        remaining &= ~edge.painted;
    }
    if (remaining.any()) return std::nullopt;
    return moves;
}

std::optional<Route> reconstruct(const Graph &graph, const std::vector<double> &solution,
                                 int upperBound, Cancellation &cancellation) {
    std::vector<int> counts;
    counts.reserve(graph.edges.size());
    int total = 0;
    for (size_t edge = 0; edge < graph.edges.size(); ++edge) {
        const double value = solution[edge];
        if (!std::isfinite(value) || value < -kProofTolerance || value > upperBound + kProofTolerance)
            return std::nullopt;
        const int rounded = static_cast<int>(std::round(value));
        if (std::abs(value - rounded) > kProofTolerance) return std::nullopt;
        total += rounded;
        if (total > upperBound) return std::nullopt;
        counts.push_back(rounded);
    }

    // Hierholzer reconstruction retains multiplicities without expanding all
    // adjacency lists. Replay below also rejects any disconnected solution.
    Route stack, route;
    route.reserve(total);
    for (;;) {
        cancellation.poll();
        const int node = stack.empty() ? 0 : graph.edges[stack.back()].destination;
        const auto &exits = graph.nodes[node].outgoing;
        const auto next = std::find_if(exits.begin(), exits.end(), [&](int e) { return counts[e] > 0; });
        if (next != exits.end()) {
            --counts[*next];
            stack.push_back(*next);
        } else {
            if (stack.empty()) break;
            route.push_back(stack.back());
            stack.pop_back();
        }
    }
    if (static_cast<int>(route.size()) != total) return std::nullopt;
    std::reverse(route.begin(), route.end());
    if (!completion(graph, route, cancellation)) return std::nullopt;
    return route;
}

void requireOK(HighsStatus status) {
    if (status != HighsStatus::kOk) throw PrismOptimizerStatusInternalError;
}

void addCuts(Highs &highs, const Cuts &cuts) {
    std::vector<HighsInt> starts, indices;
    for (const auto &cut : cuts) {
        starts.push_back(static_cast<HighsInt>(indices.size()));
        indices.insert(indices.end(), cut.begin(), cut.end());
    }
    const std::vector<double> lower(cuts.size(), 1), upper(cuts.size(), kHighsInf);
    const std::vector<double> coefficients(indices.size(), 1);
    requireOK(highs.addRows(static_cast<HighsInt>(cuts.size()), lower.data(), upper.data(),
                            static_cast<HighsInt>(indices.size()), starts.data(), indices.data(),
                            coefficients.data()));
}

// Dual simplex dictionary specialized to unit-cost swipes. Each row is
//     basic[i] = constant[i] + coefficients[i] * nonbasic.
// Initially edge counts are nonbasic and every inequality A*x >= b has
// a basic slack A*x - b. Adding a cut preserves dual feasibility, so only
// rows with a negative constant need repair. No artificial variables or
// separate feasibility phase are needed.
struct SwipeTableau {
    struct Inequality {
        std::vector<int> positive;
        std::vector<int> negative;
        int minimum;
    };

    const int edges;
    const int upperBound;
    std::vector<Inequality> inequalities;
    // Variables 0..<edges are counts, followed by one slack per inequality.
    // location[v] is its basic row or the bitwise complement of its column.
    std::vector<int> basic, nonbasic, location;
    std::vector<std::vector<double>> coefficients;
    std::vector<double> constant, cost;
    int remainingPivots = 4096;
    double objective = 0;

    SwipeTableau(int count, int limit)
        : edges(count), upperBound(limit), nonbasic(count), location(count), cost(count, 1) {
        for (int edge = 0; edge < edges; ++edge) {
            // Break equal-price pivots deterministically. At most 1024 edges
            // and 65,280 moves keep the total discount below 1/4 swipe.
            // certifiedBound always evaluates the original unit costs.
            cost[edge] -= (edge + 1) * 0x1p-28;
            nonbasic[edge] = edge;
            location[edge] = ~edge;
        }
    }

    int add(const std::vector<int> &positive, const std::vector<int> &negative, int minimum) {
        // Bound dense storage. The sparse HiGHS fallback has no such limit.
        if (inequalities.size() >= 1024) return -1;
        const int id = static_cast<int>(inequalities.size());
        inequalities.push_back({positive, negative, minimum});
        std::vector<double> row(edges);
        double value = -minimum;
        const auto include = [&](int edge, double sign) {
            const int index = location[edge];
            if (index < 0) {
                row[~index] += sign;
            } else {
                value += sign * constant[index];
                for (int j = 0; j < edges; ++j) row[j] += sign * coefficients[index][j];
            }
        };
        for (int edge : positive) include(edge, 1);
        for (int edge : negative) include(edge, -1);
        constant.push_back(value);
        coefficients.push_back(std::move(row));
        basic.push_back(edges + id);
        location.push_back(id);
        return id;
    }

    // Restore a branch's bound without discarding any connectivity cuts.
    // A basic slack shifts directly. For a nonbasic slack, substitute the
    // old slack = new slack + delta in every row of the current dictionary.
    void relax(int id, int minimum) {
        const int index = location[edges + id];
        const int delta = minimum - inequalities[id].minimum;
        inequalities[id].minimum = minimum;
        if (index >= 0) {
            constant[index] -= delta;
        } else {
            objective += delta * cost[~index];
            for (size_t i = 0; i < constant.size(); ++i)
                constant[i] += delta * coefficients[i][~index];
        }
    }

    // Treat the floating-point tableau only as a source of candidate prices.
    // For any nonnegative y and feasible walk with sum(x) <= U,
    // c*x >= y*b + U * min(0, min_j(c - y*A)_j).
    // Evaluate this on the original integer inequalities, independently of
    // the pivots. A failed pivot supplies prices for the same test with c=0.
    // Only a strictly positive bound on zero proves infeasibility.
    int certifiedBound(int failedRow = -1) const {
        constexpr int64_t scale = int64_t{1} << 30;
        std::vector<__int128> residual(edges, failedRow < 0 ? scale : 0);
        __int128 bound = 0;
        for (int row = 0; row < static_cast<int>(inequalities.size()); ++row) {
            const int index = location[edges + row];
            double price = 0;
            if (failedRow < 0) {
                if (index < 0) price = cost[~index];
            } else {
                price = index < 0 ? -coefficients[failedRow][~index] : (index == failedRow);
            }
            if (!std::isfinite(price) || price >= (1 << 20)) return -1;
            if (price <= 0) continue;
            // At most 1024 rows, 50-bit scaled prices and 16-bit bounds.
            const int64_t y = std::llround(price * scale);
            const auto &constraint = inequalities[row];
            bound += static_cast<__int128>(y) * constraint.minimum;
            for (int edge : constraint.positive) residual[edge] -= y;
            for (int edge : constraint.negative) residual[edge] += y;
        }
        const auto least = *std::min_element(residual.begin(), residual.end());
        if (least < 0) bound += least * upperBound;
        if (failedRow >= 0) return bound > 0 ? upperBound + 1 : -1;
        if (bound <= 0) return 0;
        return static_cast<int>(std::min<__int128>(upperBound + 1, (bound + scale - 1) / scale));
    }

    void pivot(int row, int column) {
        auto &entering = coefficients[row];
        const double factor = -1 / entering[column];
        entering[column] = -1;
        for (double &value : entering) value *= factor;
        constant[row] *= factor;
        const auto eliminate = [&](std::vector<double> &line, double weight) {
            line[column] = 0;
            for (int j = 0; j < edges; ++j) line[j] += weight * entering[j];
        };
        for (int i = 0; i < static_cast<int>(constant.size()); ++i) {
            if (i == row) continue;
            const double weight = coefficients[i][column];
            if (std::abs(weight) < 1e-11) continue;
            constant[i] += weight * constant[row];
            eliminate(coefficients[i], weight);
        }
        objective += cost[column] * constant[row];
        eliminate(cost, cost[column]);
        std::swap(basic[row], nonbasic[column]);
        location[basic[row]] = row;
        location[nonbasic[column]] = ~column;
    }

    // Estimate the cost of moving each fractional edge to either adjacent
    // integer. A nonbasic variable can change this edge by line[j] per unit
    // at reduced cost cost[j]. Favor a split with an expensive alternative
    // and try its cheaper side first. Prices guide ordering only.
    struct Branch { int edge; bool highFirst; };

    std::optional<Branch> chooseBranch(const std::vector<double> &values) const {
        std::optional<Branch> split;
        double best = -1;
        for (int edge = 0; edge < edges; ++edge) {
            const double value = values[edge];
            if (std::abs(value - std::round(value)) <= kProofTolerance) continue;
            const auto &line = coefficients[location[edge]];
            double high = kHighsInf, low = kHighsInf;
            for (int j = 0; j < edges; ++j) {
                if (line[j] > 1e-8) high = std::min(high, cost[j] / line[j]);
                if (line[j] < -1e-8) low = std::min(low, -cost[j] / line[j]);
            }
            high *= std::ceil(value) - value;
            low *= value - std::floor(value);
            const double penalty = std::max(low, high);
            if (penalty > best) {
                best = penalty;
                split = Branch{edge, high <= low + 1e-8};
            }
        }
        return split;
    }

    int optimize(Cancellation &cancellation, int limit) {
        bool checkedEarly = false;
        for (;;) {
            cancellation.poll();
            // A dual bound can rule out improvement even before the primal
            // solution is feasible. The estimate only triggers an exact check.
            if (!checkedEarly && objective > limit - 1 + kProofTolerance) {
                const int bound = certifiedBound();
                if (bound >= limit) return bound;
                checkedEarly = true;
            }
            // Repair the most negative basic variable at minimum cost per
            // unit. Prefer the larger pivot on ties for numerical stability.
            const auto worst = std::min_element(constant.begin(), constant.end());
            if (*worst >= -1e-8) return certifiedBound();
            const int row = static_cast<int>(worst - constant.begin());
            const auto &line = coefficients[row];
            int column = -1;
            double ratio = kHighsInf;
            for (int j = 0; j < edges; ++j) {
                if (line[j] <= 1e-8) continue;
                const double next = cost[j] / line[j];
                if (next < ratio - 1e-9 ||
                    (next < ratio + 1e-9 && (column < 0 || line[j] > line[column]))) {
                    ratio = next;
                    column = j;
                }
            }
            if (column < 0) return certifiedBound(row);
            if (remainingPivots-- == 0) return -1;
            pivot(row, column);
        }
    }
};

struct RouteSearch {
    const Graph &graph;
    Cancellation &cancellation;
    const int upperBound;
    Route &best;
    SwipeTableau lp;
    int remainingRelaxations = 512;

    int incumbent() const {
        return best.empty() ? upperBound + 1 : static_cast<int>(best.size());
    }

    bool prove() {
        for (const auto &requirement : graph.requirements) {
            if (lp.add(requirement, {}, 1) < 0) return false;
        }
        // Net arrivals sum to zero. Lower bounds of -1 at the start and
        // zero elsewhere therefore imply the matching upper bounds too.
        for (size_t node = 0; node < graph.nodes.size(); ++node) {
            cancellation.poll();
            if (lp.add(graph.nodes[node].incoming, graph.nodes[node].outgoing, node == 0 ? -1 : 0) < 0)
                return false;
        }
        return explore(0);
    }

    bool explore(int depth) {
        if (depth >= 64) return false;
        while (remainingRelaxations > 0) {
            --remainingRelaxations;
            const int bound = lp.optimize(cancellation, incumbent());
            if (bound < 0) return false;
            if (bound >= incumbent()) return true;

            bool integral = true;
            std::vector<double> values(lp.edges);
            for (int edge = 0; edge < lp.edges; ++edge) {
                const int row = lp.location[edge];
                if (row < 0) continue;
                const double value = lp.constant[row];
                if (!std::isfinite(value) || value < -kProofTolerance ||
                    value > upperBound + kProofTolerance) return false;
                values[edge] = value;
                if (std::abs(value - std::round(value)) > kProofTolerance) integral = false;
            }
            if (integral) {
                if (auto candidate = reconstruct(graph, values, upperBound, cancellation)) {
                    if (static_cast<int>(candidate->size()) != bound) return false;
                    best = std::move(*candidate);
                    return true;
                }
            }
            const auto cuts = CoverageNetwork(graph, values).separate(cancellation);
            if (!cuts.empty()) {
                for (const auto &cut : cuts) {
                    if (lp.add(cut, {}, 1) < 0) return false;
                }
                continue;
            }
            if (integral) return false;
            const auto choice = lp.chooseBranch(values);
            if (!choice) return false;
            const int split = choice->edge;
            const bool highFirst = choice->highFirst;

            // Partition all integer counts into x <= floor and x >= floor+1.
            // Relax each branch row back to a bound valid for the whole search.
            const int floor = static_cast<int>(std::floor(values[split]));
            const auto branch = [&](bool high) {
                const int id = high ? lp.add({split}, {}, floor + 1) : lp.add({}, {split}, -floor);
                if (id < 0 || !explore(depth + 1)) return false;
                lp.relax(id, high ? 0 : -upperBound);
                return true;
            };
            return branch(highFirst) && (incumbent() <= bound || branch(!highFirst));
        }
        return false;
    }
};

struct Proof {
    Route route;
    double bound;
};

// Unrestricted fallback. Only a verified incumbent survives the dense search.
Proof solveMip(const Graph &graph, const Route &best, int upperBound, Cancellation &cancellation) {
    Highs highs;
    HighsOptions options;
    options.output_flag = options.log_to_console = false;
    options.threads = 1;
    options.parallel = kHighsOffString;
    options.time_limit = kHighsInf;
    options.mip_max_nodes = kHighsIInf;
    options.mip_rel_gap = options.mip_abs_gap = 0;
    options.mip_feasibility_tolerance = 1e-8;
    options.primal_feasibility_tolerance = options.dual_feasibility_tolerance = 1e-8;
    requireOK(highs.passOptions(options));

    const HighsCallbackFunctionType callback = [](int, const std::string &,
        const HighsCallbackOutput *, HighsCallbackInput *input, void *context) {
        auto &token = *static_cast<Cancellation *>(context);
        if (input && token.check()) input->user_interrupt = true;
    };
    requireOK(highs.setCallback(callback, &cancellation));
    for (const int type : {kCallbackSimplexInterrupt, kCallbackIpmInterrupt, kCallbackMipInterrupt})
        requireOK(highs.startCallback(type));

    cancellation.poll();
    requireOK(highs.passModel(makeModel(graph, upperBound, cancellation)));
    HighsSolution warmStart;
    if (!best.empty()) {
        warmStart.col_value.assign(graph.edges.size(), 0);
        for (int edge : best) ++warmStart.col_value[edge];
        warmStart.value_valid = true;
    }

    // Strengthen the continuous relaxation first, reusing its simplex basis.
    // Integer optima can expose new disconnected cycles, so separate again
    // after each MIP solve. Every added row is valid for every covering walk.
    bool enforcingIntegrality = false;
    for (;;) {
        if (enforcingIntegrality && warmStart.value_valid &&
            highs.setSolution(warmStart) == HighsStatus::kError)
            throw PrismOptimizerStatusInternalError;
        cancellation.poll();
        const auto runStatus = highs.run();
        cancellation.poll();
        if (runStatus == HighsStatus::kError) throw PrismOptimizerStatusInternalError;
        if (highs.getModelStatus() == HighsModelStatus::kInfeasible)
            throw PrismOptimizerStatusInfeasible;
        const auto &solution = highs.getSolution();
        if (highs.getModelStatus() != HighsModelStatus::kOptimal || !solution.value_valid ||
            solution.col_value.size() != graph.edges.size() ||
            !std::all_of(solution.col_value.begin(), solution.col_value.end(),
                         [](double value) { return std::isfinite(value); }))
            throw PrismOptimizerStatusUnproven;

        const auto cuts = CoverageNetwork(graph, solution.col_value).separate(cancellation);
        if (!cuts.empty()) {
            addCuts(highs, cuts);
            continue;
        }
        if (enforcingIntegrality) break;
        const std::vector<HighsVarType> types(graph.edges.size(), HighsVarType::kInteger);
        requireOK(highs.changeColsIntegrality(0, static_cast<int>(types.size()) - 1, types.data()));
        enforcingIntegrality = true;
    }

    auto route = reconstruct(graph, highs.getSolution().col_value, upperBound, cancellation);
    if (!route) throw PrismOptimizerStatusUnproven;
    const int minimum = static_cast<int>(route->size());
    const auto &info = highs.getInfo();
    const double bound = info.mip_dual_bound;
    if (!std::isfinite(info.objective_function_value) || !std::isfinite(bound) ||
        std::abs(info.objective_function_value - minimum) > kProofTolerance ||
        bound > minimum + kProofTolerance ||
        std::ceil(bound - kProofTolerance) != minimum)
        throw PrismOptimizerStatusUnproven;
    return {std::move(*route), bound};
}

Proof prove(const Graph &graph, const uint8_t *hint, int hintCount, Cancellation &cancellation) {
    if (auto exact = solveSmallGraph(graph, cancellation)) {
        const auto bound = static_cast<double>(exact->size());
        return {std::move(*exact), bound};
    }

    // Between first-paint events, a shortest walk never repeats a stop.
    // N stops × R remaining cells thus bounds an optimum even without a hint.
    const int universal = static_cast<int>(graph.nodes.size() * graph.remaining.count());
    auto best = verifiedHint(graph, hint, hintCount, cancellation);
    for (int offset = 0; offset < 4; ++offset) {
        auto route = greedyRoute(graph, offset, cancellation);
        if (!route.empty() && (best.empty() || route.size() < best.size())) best = std::move(route);
        if (!best.empty()) break;
    }
    if (static_cast<int>(best.size()) > universal) best.clear();
    const auto limit = [&] { return best.empty() ? universal : static_cast<int>(best.size()); };
    const int upperBound = limit();

    // Release the dense tableau before starting HiGHS. Search can improve
    // the replayed incumbent even when it cannot certify optimality.
    const bool proved = RouteSearch{graph, cancellation, upperBound, best,
        SwipeTableau(static_cast<int>(graph.edges.size()), upperBound)}.prove();
    cancellation.poll();
    if (!proved) {
        best.resize(completion(graph, best, cancellation).value_or(0));
        return solveMip(graph, best, limit(), cancellation);
    }
    if (best.empty()) throw PrismOptimizerStatusInfeasible;
    const auto bound = static_cast<double>(best.size());
    return {std::move(best), bound};
}

PrismOptimizerResult solve(int width, int height, const uint8_t *open, int start,
                           const uint8_t *initiallyPainted,
                           const uint8_t *hint, int hintCount, Cancellation cancellation,
                           uint8_t *output, int capacity) try {
    if (width < 1 || height < 1 || width > 16 || height > 16 || !open ||
        start < 0 || start >= width * height || hintCount < 0 ||
        (hintCount > 0 && !hint) || capacity < 0 || (capacity > 0 && !output))
        return failure(PrismOptimizerStatusInvalidInput);
    Cells remaining;
    for (int cell = 0; cell < width * height; ++cell) {
        const int painted = initiallyPainted ? initiallyPainted[cell] : cell == start;
        if (open[cell] > 1 || painted > open[cell]) return failure(PrismOptimizerStatusInvalidInput);
        if (open[cell] && !painted) remaining.set(cell);
    }
    if (initiallyPainted && !initiallyPainted[start]) return failure(PrismOptimizerStatusInvalidInput);
    cancellation.poll();
    if (remaining.none()) return {PrismOptimizerStatusOptimal, 0, 0, 0};
    const auto graph = makeGraph(width, height, open, start, remaining, cancellation);
    const auto [route, bound] = prove(graph, hint, hintCount, cancellation);
    const int moves = static_cast<int>(route.size());
    if (completion(graph, route, cancellation) != moves) return failure(PrismOptimizerStatusUnproven);
    cancellation.poll();
    if (capacity < moves) return {PrismOptimizerStatusInsufficientCapacity, -1, moves, bound};
    std::transform(route.begin(), route.end(), output, [&](int edge) { return graph.edges[edge].direction; });
    return {PrismOptimizerStatusOptimal, moves, moves, bound};
} catch (PrismOptimizerStatus status) {
    return failure(status);
} catch (...) {
    // Includes allocation failures. No C++ exception may cross into Swift.
    return failure(PrismOptimizerStatusInternalError);
}

} // namespace

extern "C" PrismOptimizerResult PrismOptimizerSolve(
    int32_t width, int32_t height, const uint8_t *open_cells, int32_t start_index,
    const uint8_t *hint_directions, int32_t hint_count,
    PrismOptimizerCancelCallback cancel, void *context,
    uint8_t *route_out, int32_t route_capacity
) {
    return solve(width, height, open_cells, start_index, nullptr, hint_directions, hint_count,
                 {cancel, context}, route_out, route_capacity);
}

extern "C" PrismOptimizerResult PrismOptimizerSolveState(
    int32_t width, int32_t height, const uint8_t *open_cells, int32_t position_index,
    const uint8_t *painted_cells, const uint8_t *hint_directions, int32_t hint_count,
    PrismOptimizerCancelCallback cancel, void *context,
    uint8_t *route_out, int32_t route_capacity
) {
    if (!painted_cells) return failure(PrismOptimizerStatusInvalidInput);
    return solve(width, height, open_cells, position_index, painted_cells, hint_directions, hint_count,
                 {cancel, context}, route_out, route_capacity);
}
