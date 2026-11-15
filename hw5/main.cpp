#include <fstream>
#include <iostream>

#include "SolutionQueue.h"

using namespace std;

void sequential() {
    SolutionQueue q;
    for (int i = 1; i <= 10; i++) {
        ifstream input("/home/apor/Documents/My_Things/UNI/PPD/hw5/files/project" + to_string(i) + ".txt");
        int id, x;
        while (input >> id >> x) {
            q.add(id, x);
        }
    }

    ofstream output("/home/apor/Documents/My_Things/UNI/PPD/hw5/Results.txt");
    while (!q.isEmpty()) {
        Node n = q.pop();
        output<<n.ID<<" "<<n.grade / 10.0<<endl;
    }
}

int main() {
    sequential();
}
