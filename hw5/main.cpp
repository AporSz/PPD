#include <fstream>
#include <iostream>
#include <chrono>
#include <charconv>
#include <queue>
#include <vector>
#include <mutex>
#include <semaphore>
#include <tuple>
#include <thread>
#include <filesystem>
#include <string>
#include <stdexcept>

#include "SolutionQueue.h"

using namespace std;

const filesystem::path project_directory = filesystem::path(__FILE__).parent_path();

counting_semaphore<> available{0};
mutex queue_mutex;
mutex list_mutex;

SolutionQueue l;
queue<tuple<int,int>> q;

void sequential() {
    SolutionQueue q;
    for (int i = 1; i <= 10; i++) {
        ifstream input(project_directory / "files" / ("project" + to_string(i) + ".txt"));
        int id, x;
        while (input >> id >> x) {
            q.add(id, x);
        }
    }

    ofstream output(project_directory / "S_Results.txt");
    while (!q.isEmpty()) {
        Node n = q.pop();
        output<<n.ID<<" "<<n.grade / 10.0<<endl;
    }
}

void producer(int start, int end) {
    for (int i = start; i < end; i++) {
        ifstream input(project_directory / "files" / ("project" + to_string(i + 1) + ".txt"));
        int id, x;
        while (input >> id >> x) {
            {
                lock_guard lock(queue_mutex);
                q.emplace(id, x);
            }
            available.release();
        }
    }
}

void consumer() {
    available.acquire();
    tuple<int, int> result;
    {
        lock_guard lock(queue_mutex);
        result = q.front();
        q.pop();
    }
    int id = get<0>(result);
    int x = get<1>(result);
    if (id != -1)
    {
        lock_guard lock(list_mutex);
        l.add(id, x);
    }
    while (id != -1) {
        available.acquire();
        {
            lock_guard lock(queue_mutex);
            result = q.front();
            q.pop();
        }
        id = get<0>(result);
        x = get<1>(result);
        if (id != -1)
        {
            lock_guard lock(list_mutex);
            l.add(id, x);
        }
    }
}

void multi_threaded(int p, int pr) {
    vector<thread> producers;
    vector<thread> consumers;

    int size = 10 / pr;
    int extra = 10 % pr;
    int start = 0;

    for (int i = 0; i < pr - 1; i++) {
        int end = start + size;
        if (i < extra) {
            end++;
        }
        producers.emplace_back(producer, start, end);
        start = end;
    }

    for (int i = 0; i < p - pr; i++) {
        consumers.emplace_back(consumer);
    }

    int end = start + size;
    producer(start, end);

    for (auto &t : producers) {
        t.join();
    }

    for (int i = 0; i < p - pr; i++) {
        {
            lock_guard lock(queue_mutex);
            q.emplace(-1, 0);
        }
        available.release();
    }

    for (auto &t : consumers) {
        t.join();
    }

    ofstream output(project_directory / "Results.txt");
    while (!l.isEmpty()) {
        Node n = l.pop();
        output<<n.ID<<" "<<n.grade / 10.0<<endl;
    }
}

int parse_positive_integer(const string& argument) {
    int value;
    const char* begin = argument.data();
    const char* end = begin + argument.size();
    const auto result = from_chars(begin, end, value);
    if (result.ec != errc() || result.ptr != end || value <= 0) {
        throw invalid_argument("p and pr must be positive integers.");
    }
    return value;
}

int main(int argc, char* argv[]) {
    if (argc != 4) {
        cerr << "Usage: hw5 <p> <pr> <s|m>\n";
        return 1;
    }

    int p;
    int pr;
    try {
        p = parse_positive_integer(argv[1]);
        pr = parse_positive_integer(argv[2]);
    } catch (const invalid_argument& error) {
        cerr << "Error: " << error.what() << '\n';
        return 1;
    }

    const string type = argv[3];
    if (type != "s" && type != "m") {
        cerr << "Error: type must be 's' (sequential) or 'm' (multi-threaded).\n";
        return 1;
    }

    if (type == "m" &&
        ((p != 4 && p != 8 && p != 16) || (pr != 2 && pr != 3) || pr >= p)) {
        cerr << "Error: mode 'm' requires p=4, 8, or 16 and pr=2 or 3.\n";
        return 1;
    }

    const auto start = chrono::steady_clock::now();
    if (type == "s") {
        sequential();
    } else {
        multi_threaded(p, pr);
    }
    const auto finish = chrono::steady_clock::now();

    const chrono::duration<double> elapsed = finish - start;
    cout << "Execution time: " << elapsed.count() << " seconds\n";
    return 0;
}
