//
// Created by apor on 11/15/26.
//

#include "Queue.h"

Queue::Queue() {
    this->head = nullptr;
    this->tail = nullptr;
}

bool Queue::isEmpty() {
    return this->head == nullptr;
}

void Queue::add(int ID, int grade) {
    if (this->isEmpty()) {
        this->head = new Node(ID, grade, nullptr);
    }
    else {
        if (ID < this->head->ID) {
            Node* temp = new Node(ID, grade, this->head);
            this->head = temp;
        }
        else {
            Node* aux = this->head;
            while (aux != nullptr && aux->ID < ID) {
                aux = aux->next;
            }

        }
    }
}
